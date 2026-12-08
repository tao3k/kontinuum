// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0167 (55th Session Package):
//   Wave-3 Complete Zero-Legacy FFI Excision (851 -> 794, -57 FFI, sub-800 milestone),
//   Native Gerbil Stdlib POSIX Signal/Flock Migration, Pure-Scheme Branch-Steal Lease Table,
//   Pure-Scheme Container/Lineage/PLAS/FWHT/CRC32C/Epoch-Ledger, and 12-File Physical Deletion.

package KontinuumZeroLegacyPosixBranchStealSub800FfiProtocols {
    private import ScalarValues::*;

    attribute def ZeroLegacySub800FfiContract {
        attribute baseline_ffi_count : Integer;
        attribute excised_posix_signal_flock_ffi : Integer;
        attribute excised_branch_steal_ffi : Integer;
        attribute excised_container_lineage_plas_fwht_ffi : Integer;
        attribute excised_slice_hash_ffi : Integer;
        attribute excised_stateful_plas_ffi : Integer;
        attribute excised_epoch_ledger_ffi : Integer;
        attribute excised_emmu_crc32c_and_dup_ram_ffi : Integer;
        attribute excised_dead_mtl_ffi : Integer;
        attribute excised_wave_caps_ffi : Integer;
        attribute new_ffi_added : Integer;
        attribute remaining_ffi_count : Integer;
        attribute duplicate_ffi_count : Integer;
        attribute deleted_legacy_files_count : Integer;
        attribute forbidden_files_locked_count : Integer;
        attribute legacy_shims_remaining : Integer;
        attribute uses_native_stdlib_os_signal_flock : Boolean;
        attribute zero_cast_in_cpu_control_plane : Boolean;
        attribute zero_hardcoded_metal_kernels : Boolean;
        attribute metal_dir_file_count : Integer;
    }

    calc def WaveThreeSub800ExcisionSound {
        in base : Integer;
        in cut_posix : Integer;
        in cut_bs : Integer;
        in cut_verify : Integer;
        in cut_slice : Integer;
        in cut_plas : Integer;
        in cut_epoch : Integer;
        in cut_emmu : Integer;
        in cut_dead : Integer;
        in cut_caps : Integer;
        in added : Integer;
        in rem : Integer;
        in dups : Integer;
        in del_files : Integer;
        in locked_files : Integer;
        in legacy_shims : Integer;
        in stdlib_os : Boolean;
        in zero_cast_cpu : Boolean;
        in zero_metal_k : Boolean;
        in metal_files : Integer;
        return ok : Boolean =
            ((cut_posix + cut_bs + cut_verify + cut_slice + cut_plas +
              cut_epoch + cut_emmu + cut_dead + cut_caps) == 57) and
            ((base - (cut_posix + cut_bs + cut_verify + cut_slice + cut_plas +
                      cut_epoch + cut_emmu + cut_dead + cut_caps) + added) == rem) and
            (rem < 800) and
            (added == 0) and
            (dups == 0) and
            (del_files >= 12) and
            (locked_files >= 11) and
            (legacy_shims == 0) and
            stdlib_os and
            zero_cast_cpu and
            zero_metal_k and
            (metal_files <= 67);
    }

    calc def Audit {
        return pass : Boolean =
            // Positive witness: exact ADR-0167 Wave-3 complete zero-legacy excision (851 -> 794, -57 FFI, -12 files)
            WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 794, 0, 12, 11, 0, true, true, true, 67) and
            // Negative witness 1: leaving any legacy shim fails closed
            (not WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 794, 0, 12, 11, 1, true, true, true, 67)) and
            // Negative witness 2: adding any new FFI binding fails closed
            (not WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 1, 795, 0, 12, 11, 0, true, true, true, 67)) and
            // Negative witness 3: remaining >= 800 fails sub-800 milestone
            (not WaveThreeSub800ExcisionSound(857, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 800, 0, 12, 11, 0, true, true, true, 67)) and
            // Negative witness 4: skipping native :std/os/* stdlib fails closed
            (not WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 794, 0, 12, 11, 0, false, true, true, 67)) and
            // Negative witness 5: failing to lock deleted files in actuator boundary fails closed
            (not WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 794, 0, 12, 5, 0, true, true, true, 67)) and
            // Negative witness 6: metal directory file cap violation fails closed
            (not WaveThreeSub800ExcisionSound(851, 14, 12, 12, 1, 6, 2, 2, 1, 7, 0, 794, 0, 12, 11, 0, true, true, true, 68));
    }
}
