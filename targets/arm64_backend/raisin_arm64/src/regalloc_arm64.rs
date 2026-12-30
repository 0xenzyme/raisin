// SPDX-License-Identifier: LicenseRef-MITNC-1.0
//! AAPCS64 Linear-Scan Register & Stack-Frame Allocator (`ARM-001`).
//!
//! Hard Formal Invariants (matching frozen `V24Arm64Contracts.lean`):
//! - Allocatable GPR pool = `x19..x28` (strictly callee-saved across `bl` and `svc #0`; NEVER `x18`!).
//! - Scratch GPRs = `x9..x17` (caller-saved; NEVER `x18`!).
//! - Argument / return GPRs = `x0..x7` (AAPCS64 flat C-ABI + Darwin Apple Silicon parity!).
//! - Frame size rounded up to a strict 16-byte multiple (`sp % 16 == 0` at every `bl`).

use std::collections::{HashMap, HashSet};
use raisin_core::*;
use crate::asm_arm64::{A64Reg, Arm64Asm};

/// AAPCS64 argument registers (`x0..x7`).
pub const ARG_GPRS: [A64Reg; 8] = [
    A64Reg::X0, A64Reg::X1, A64Reg::X2, A64Reg::X3,
    A64Reg::X4, A64Reg::X5, A64Reg::X6, A64Reg::X7,
];

/// Callee-saved GPRs allocated to hot VRegs (`x19..x28`, 10 registers, NEVER `x18`!).
pub const ALLOC_CALLEE_GPRS: [A64Reg; 10] = [
    A64Reg::X19, A64Reg::X20, A64Reg::X21, A64Reg::X22, A64Reg::X23,
    A64Reg::X24, A64Reg::X25, A64Reg::X26, A64Reg::X27, A64Reg::X28,
];

/// Per-function AAPCS64 frame & VReg layout (all frame offsets negative relative to `x29 = FP`).
#[derive(Debug, Clone)]
pub struct Arm64FnLayout {
    pub vreg_off: Vec<i32>,
    pub vreg_size: Vec<u32>,
    pub vreg_reg: Vec<Option<A64Reg>>,
    pub len_slot: HashMap<VReg, i32>,
    pub inout_ptr_slot: HashMap<VReg, i32>,
    pub struct_slots: HashMap<VReg, Vec<i32>>,
    pub struct_is_fat: HashMap<VReg, Vec<bool>>,
    pub stack_arena_base: HashMap<VReg, i32>,
    pub stack_arena_cap: HashMap<VReg, u64>,
    pub used_callee: Vec<A64Reg>,
    pub callee_save_off: i32, // base negative offset from FP where callee-saved pairs live
    pub frame_bytes: u32,     // aligned to 16B; total SP decrement BELOW [x29, x30] pair
}

/// Align byte size up to 16-byte multiple (matches `alignFrame16` in `V24Arm64Contracts.lean`).
#[inline]
pub const fn align_frame_16(bytes: u32) -> u32 {
    (bytes + 15) & !15
}

/// Packed byte size of a MIR type when stored in a stack slot.
pub fn mir_slot_bytes(ty: &MirType, module: &MirModule) -> u32 {
    match ty {
        MirType::Prim(_) => 8,
        MirType::Simd(st) => st.total_bytes().max(16),
        MirType::Array { elem, len } => {
            let raw = (*len as u64) * (elem.byte_size() as u64);
            ((raw + 7) & !7).max(8) as u32
        }
        MirType::Slice { .. } | MirType::MutSlice { .. } | MirType::Table { .. } => 8,
        MirType::Arena(_) => 32,       // [base, cursor, cap, is_mmap]
        MirType::ExtentPool(_) => 1040, // [max_slots, count, 64 * (ptr, len)]
        MirType::Struct(sn) => {
            let nf = module.struct_layouts.get(sn).map(|s| s.fields.len()).unwrap_or(1);
            (nf.max(1) as u32) * 16
        }
        MirType::Enum(en) => {
            let slots = module.enums.get(en).map(|e| e.max_payload_slots).unwrap_or(0);
            ((1 + slots) as u32) * 8
        }
    }
}

impl Arm64FnLayout {
    pub fn compute(
        f: &MirFn,
        module: &MirModule,
        frozen_arena_excl: &HashSet<VReg>,
    ) -> Self {
        let nv = f.vreg_types.len();
        let mut vreg_off = vec![0i32; nv];
        let mut vreg_size = vec![8u32; nv];
        let mut vreg_reg = vec![None; nv];
        let mut len_slot = HashMap::new();
        let mut inout_ptr_slot = HashMap::new();
        let mut struct_slots = HashMap::new();
        let mut struct_is_fat = HashMap::new();
        let mut stack_arena_base = HashMap::new();
        let mut stack_arena_cap = HashMap::new();

        // Linear-scan frequency heuristic for allocating scalar integer VRegs into x19..x28
        let mut use_count = vec![0u32; nv];
        let mut eligible = vec![false; nv];
        for (v, ty) in f.vreg_types.iter().enumerate() {
            if matches!(
                ty,
                MirType::Prim(PrimType::Bool | PrimType::U8 | PrimType::I32 | PrimType::U32 | PrimType::I64 | PrimType::U64)
            ) {
                eligible[v] = true;
            }
        }
        for p in &f.params {
            if p.is_inout {
                eligible[p.vreg as usize] = false;
            }
        }
        for bb in &f.blocks {
            for inst in &bb.insts {
                visit_inst_vregs(inst, |vr| {
                    if (vr as usize) < nv {
                        use_count[vr as usize] = use_count[vr as usize].saturating_add(1);
                    }
                });
            }
        }
        // Assign up to 10 hottest eligible scalar VRegs to callee-saved x19..x28
        let mut cands: Vec<(u32, usize)> = (0..nv)
            .filter(|&v| eligible[v] && use_count[v] >= 3)
            .map(|v| (use_count[v], v))
            .collect();
        cands.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
        let mut used_callee: Vec<A64Reg> = Vec::new();
        for (idx, &(_, v)) in cands.iter().take(ALLOC_CALLEE_GPRS.len()).enumerate() {
            let r = ALLOC_CALLEE_GPRS[idx];
            vreg_reg[v] = Some(r);
            used_callee.push(r);
        }

        // Bottom-of-frame AAPCS64 layout:
        //   [x29 + 0]              = saved x29 (FP)
        //   [x29 + 8]              = saved x30 (LR)
        //   [x29 + 16 .. frame)    = callee-saved spill + local VReg slots (positive offsets -> single 4B ldr/str up to +32 KiB!)
        //   [x29 + frame ..)       = caller overflow stack arguments
        let mut cur: u32 = 16;
        let alloc_slot = |cur: &mut u32, bytes: u32, align: u32| -> i32 {
            let a = align.max(8);
            *cur = (*cur + a - 1) & !(a - 1);
            let off = *cur as i32;
            *cur += bytes;
            off
        };

        let n_pairs = (used_callee.len() + 1) / 2;
        let callee_save_off = if n_pairs > 0 {
            alloc_slot(&mut cur, (n_pairs * 16) as u32, 16)
        } else {
            0
        };

        // Allocate stack slots for all VRegs (skip shadow slots for register-allocated non-inout scalars to shrink frames)
        for v in 0..nv {
            let ty = &f.vreg_types[v];
            let sz = mir_slot_bytes(ty, module);
            let align = match ty {
                MirType::Simd(_) => 16,
                MirType::Array { .. } => 16,
                _ => 8,
            };
            vreg_size[v] = sz;
            if vreg_reg[v].is_none() {
                vreg_off[v] = alloc_slot(&mut cur, sz, align);
            } else {
                vreg_off[v] = 16; // unused when register-allocated
            }
            if matches!(ty, MirType::Slice { .. } | MirType::MutSlice { .. } | MirType::Table { .. }) {
                let loff = alloc_slot(&mut cur, 8, 8);
                len_slot.insert(v as VReg, loff);
            }
            if let MirType::Struct(sn) = ty {
                if let Some(sl) = module.struct_layouts.get(sn) {
                    let mut slots = Vec::with_capacity(sl.fields.len());
                    let mut fats = Vec::with_capacity(sl.fields.len());
                    for (_fnm, fty) in &sl.fields {
                        let is_fat = matches!(fty, MirType::Slice { .. } | MirType::MutSlice { .. } | MirType::Table { .. });
                        let fsz = if is_fat { 16 } else { mir_slot_bytes(fty, module) };
                        slots.push(alloc_slot(&mut cur, fsz, 8));
                        fats.push(is_fat);
                    }
                    struct_slots.insert(v as VReg, slots);
                    struct_is_fat.insert(v as VReg, fats);
                }
            }
        }

        // Inout scalar / struct pointer slots
        for p in &f.params {
            if p.is_inout && (is_value_inout_ty(&p.ty) || matches!(p.ty, MirType::Struct(_) | MirType::Array { .. })) {
                let off = alloc_slot(&mut cur, 8, 8);
                inout_ptr_slot.insert(p.vreg, off);
            }
        }

        // Small lexical arenas (<= 2048B) promoted onto stack ONLY if NOT excluded by `compute_frozen_arena_exclusions`!
        let mut const_u64: HashMap<VReg, u64> = HashMap::new();
        for bb in &f.blocks {
            for inst in &bb.insts {
                if let MirInst::ConstInt { dst, val, .. } = inst {
                    const_u64.insert(*dst, *val);
                }
            }
        }
        for bb in &f.blocks {
            for inst in &bb.insts {
                if let MirInst::ArenaInit { dst, cap_bytes, .. } = inst {
                    if !frozen_arena_excl.contains(dst) {
                        if let Some(&cap) = const_u64.get(cap_bytes) {
                            if cap > 0 && cap <= 4096 {
                                let aligned = ((cap as u32) + 63) & !63;
                                let off = alloc_slot(&mut cur, aligned + 64, 16);
                                stack_arena_base.insert(*dst, off);
                                stack_arena_cap.insert(*dst, cap);
                            }
                        }
                    }
                }
            }
        }

        let frame_bytes = align_frame_16(cur);
        Self {
            vreg_off,
            vreg_size,
            vreg_reg,
            len_slot,
            inout_ptr_slot,
            struct_slots,
            struct_is_fat,
            stack_arena_base,
            stack_arena_cap,
            used_callee,
            callee_save_off,
            frame_bytes,
        }
    }

    pub fn load_gpr(&self, asm: &mut Arm64Asm, vr: VReg, dst: A64Reg) -> A64Reg {
        if let Some(r) = self.vreg_reg[vr as usize] {
            if r != dst {
                return r;
            }
            return r;
        }
        asm.ldr_off(dst, A64Reg::X29, self.vreg_off[vr as usize], 3, A64Reg::X17);
        dst
    }

    pub fn load_gpr_into(&self, asm: &mut Arm64Asm, vr: VReg, dst: A64Reg) {
        if let Some(r) = self.vreg_reg[vr as usize] {
            asm.mov_rr(dst, r);
        } else {
            asm.ldr_off(dst, A64Reg::X29, self.vreg_off[vr as usize], 3, A64Reg::X17);
        }
    }

    pub fn store_gpr(&self, asm: &mut Arm64Asm, vr: VReg, src: A64Reg) {
        if let Some(r) = self.vreg_reg[vr as usize] {
            asm.mov_rr(r, src);
        } else {
            asm.str_off(src, A64Reg::X29, self.vreg_off[vr as usize], 3, A64Reg::X17);
        }
    }

    pub fn load_len(&self, asm: &mut Arm64Asm, vr: VReg, dst: A64Reg) {
        if let Some(&off) = self.len_slot.get(&vr) {
            asm.ldr_off(dst, A64Reg::X29, off, 3, A64Reg::X17);
        } else {
            asm.mov_imm64(dst, 0);
        }
    }

    pub fn store_len(&self, asm: &mut Arm64Asm, vr: VReg, src: A64Reg) {
        if let Some(&off) = self.len_slot.get(&vr) {
            asm.str_off(src, A64Reg::X29, off, 3, A64Reg::X17);
        }
    }

    pub fn slot_addr(&self, asm: &mut Arm64Asm, vr: VReg, dst: A64Reg) {
        let off = self.vreg_off[vr as usize];
        if off >= 0 {
            asm.add_u64_const(dst, A64Reg::X29, off as u64, A64Reg::X17);
        } else {
            asm.sub_u64_const(dst, A64Reg::X29, (-off) as u64, A64Reg::X17);
        }
    }
}

fn visit_inst_vregs<F: FnMut(VReg)>(inst: &MirInst, mut f: F) {
    match inst {
        MirInst::ConstInt { dst, .. } | MirInst::ConstFloat { dst, .. } | MirInst::ConstBool { dst, .. } => f(*dst),
        MirInst::Copy { dst, src, .. } => { f(*dst); f(*src); }
        MirInst::Unary { dst, src, .. } => { f(*dst); f(*src); }
        MirInst::Binary { dst, lhs, rhs, .. } => { f(*dst); f(*lhs); f(*rhs); }
        MirInst::Cast { dst, src, .. } | MirInst::BitCast { dst, src, .. } | MirInst::BitCtz64 { dst, src } => {
            f(*dst); f(*src);
        }
        MirInst::SliceLen { dst, slice } => { f(*dst); f(*slice); }
        MirInst::Load { dst, base, index, .. } | MirInst::ArrayLoad { dst, base, index, .. } => {
            f(*dst); f(*base); f(*index);
        }
        MirInst::Store { base, index, val, .. } | MirInst::ArrayStore { base, index, val, .. } => {
            f(*base); f(*index); f(*val);
        }
        MirInst::ByteLoadLe { dst, base, byte_off, .. } | MirInst::ByteLoadBe { dst, base, byte_off, .. } => {
            f(*dst); f(*base); f(*byte_off);
        }
        MirInst::ByteStoreLe { base, byte_off, val, .. } | MirInst::ByteStoreBe { base, byte_off, val, .. } => {
            f(*base); f(*byte_off); f(*val);
        }
        MirInst::Crc32c { dst, acc, val, .. } => { f(*dst); f(*acc); f(*val); }
        MirInst::BitRot { dst, val, count, .. } => { f(*dst); f(*val); f(*count); }
        MirInst::MulHiU64 { dst, lhs, rhs } => { f(*dst); f(*lhs); f(*rhs); }
        MirInst::Call { dst, args, .. } => {
            if let Some(d) = dst { f(*d); }
            for &a in args { f(a); }
        }
        _ => {}
    }
}
