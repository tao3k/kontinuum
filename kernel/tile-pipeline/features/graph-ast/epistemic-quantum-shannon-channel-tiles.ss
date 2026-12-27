;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Portable `S-Tile-Lang` GPU/NPU Kernels for:
;;;   1. Zero-Copy Micro-Quantum Preemption Checkpoint Gate
;;;      (`mg_micro_quantum_preempt_gate`, `PMQE-1a / 1b`);
;;;   2. Post-Shannon-Pruning Cross-Silicon Wakeup-Knee Phase-Transition &
;;;      2-Bank Interval-Colored Ping-Pong SRAM Channel Guard
;;;      (`mg_cross_silicon_pingpong_dispatch_gate`, `SIL-1 / SIL-2`).
;;;
;;; Compiles across Metal / CUDA / HIP / Ascend / Vulkan with ZERO new C11 primitives.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +pingpong-sram-bank-count-ast+
  emit-epistemic-quantum-shannon-channel-tiles-ast)

(def +pingpong-sram-bank-count-ast+ 2)

;; Kernel 1: Zero-Copy Micro-Quantum Preemption Checkpoint Gate (`PMQE-1`).
;; Checks whether an interactive decode wave has arrived AND the current hydration
;; slice reached `quantum_cap_us` while staying within `interactive_slo_cap_us`.
;; Writes a delimited resume cursor without copying any KV/state tensor bytes.
(def (%emit-micro-quantum-preempt-gate L)
  (.call L .kernel-1d-tid 'mg_micro_quantum_preempt_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'uint) 'interactive_arrived 0)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'elapsed_slice_us 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint) 'hydration_cursor_in 2)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'yield_decision_out 3)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'resume_cursor_out 4)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'copied_bytes_out 5)
          (.call L .const-arg 'uint 'quantum_cap_us 6)
          (.call L .const-arg 'uint 'srfi226_switch_us 7)
          (.call L .const-arg 'uint 'interactive_slo_cap_us 8))
    `((if (== tid (u 0))
        ((decl uint arrived (ref interactive_arrived (int 0)))
         (decl uint elapsed (ref elapsed_slice_us (int 0)))
         (decl uint cursor  (ref hydration_cursor_in (int 0)))
         (decl uint budget  (+ quantum_cap_us srfi226_switch_us))
         (decl uint do_yield (if (&& (== arrived (u 1))
                                     (&& (>= elapsed quantum_cap_us)
                                         (<= budget interactive_slo_cap_us)))
                               (u 1)
                               (u 0)))
         (set! (ref yield_decision_out (int 0)) do_yield)
         (set! (ref resume_cursor_out (int 0)) cursor)
         (set! (ref copied_bytes_out (int 0)) (u 0)))))))

;; Kernel 2: Cross-Silicon Dimensionless Phase-Transition & 2-Bank Ping-Pong SRAM Guard (`SIL-1 / SIL-2`).
;; Computes `vector_cost = m_eff * vector_cost_per_row` vs
;; `matrix_cost = wakeup_overhead + ceil(m_eff / tile_gran) * matrix_cost_per_tile`,
;; selects path `0` (Vector/AMX) or `1` (Matrix/Cube), and verifies 2-bank Ping-Pong
;; SRAM fit (`base_sram + 2 * max_stage_sram <= sram_budget_bytes`) before emitting
;; indirect persistent Super-Wave dispatch arguments.
(def (%emit-cross-silicon-pingpong-dispatch-gate L)
  (.call L .kernel-1d-tid 'mg_cross_silicon_pingpong_dispatch_gate
    (list (.call L .buf-arg (.call L .gptr-rw 'uint) 'route_path_out 0)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'routed_cost_out 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'pingpong_zero_hbm_out 2)
          (.call L .buf-arg (.call L .gptr-rw 'uint) 'indir_wave_args 3)
          (.call L .const-arg 'uint 'm_eff 4)
          (.call L .const-arg 'uint 'tile_gran 5)
          (.call L .const-arg 'uint 'wakeup_overhead 6)
          (.call L .const-arg 'uint 'vector_cost_per_row 7)
          (.call L .const-arg 'uint 'matrix_cost_per_tile 8)
          (.call L .const-arg 'uint 'base_sram 9)
          (.call L .const-arg 'uint 'max_stage_sram 10)
          (.call L .const-arg 'uint 'sram_budget_bytes 11))
    `((if (== tid (u 0))
        ((decl uint safe_gran (if (> tile_gran (u 0)) tile_gran (u 1)))
         (decl uint tiles (/ (+ m_eff (- safe_gran (u 1))) safe_gran))
         (decl uint vcost (* m_eff vector_cost_per_row))
         (decl uint mcost (+ wakeup_overhead (* tiles matrix_cost_per_tile)))
         (decl uint use_matrix (if (<= vcost mcost) (u 0) (u 1)))
         (decl uint best_cost  (if (<= vcost mcost) vcost mcost))
         (decl uint pp_sram    (+ base_sram (* (u 2) max_stage_sram)))
         (decl uint fits_sram  (if (<= pp_sram sram_budget_bytes) (u 1) (u 0)))
         (set! (ref route_path_out (int 0)) use_matrix)
         (set! (ref routed_cost_out (int 0)) best_cost)
         (set! (ref pingpong_zero_hbm_out (int 0)) fits_sram)
         (set! (ref indir_wave_args (int 0)) (if (== fits_sram (u 1)) (u 1) (u 0)))
         (set! (ref indir_wave_args (int 1)) (u 1))
         (set! (ref indir_wave_args (int 2)) (u 1)))))))

(def (emit-epistemic-quantum-shannon-channel-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-micro-quantum-preempt-gate lowering)
    (%emit-cross-silicon-pingpong-dispatch-gate lowering)))
