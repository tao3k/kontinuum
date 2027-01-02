;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT: Hardware Roofline Saturation,
;;; Certificate-Gated Dual-Rate FP16 AMX & Shannon Breakthrough (7 laws).
;;; (`t/yanxu/Runtime/lean-equivalence/hardware-roofline-oracle-test.ss`)

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.))

(export hardware-roofline-oracle-test
        step-hardware-roofline-oracle!)

(declare (block) (standard-bindings) (extended-bindings))

(def (step-hardware-roofline-oracle! rng chk!)
  (let ((hr? (oracle-bool! rng)) (hm? (oracle-bool! rng)))
    (chk! "kont_eq_hrs_q4gpu_min_batch"
          (ewm.q4gpu-arena-effective-min-batch hr? hm?)
          hr? hm?))
  (let ((ig? (oracle-bool! rng))
        (bm  (oracle-pick! rng '#(0 4 8 16 32)))
        (ms  (oracle-pick! rng '#(4096 5888 8192 11776 12288 16384))))
    (chk! "kont_eq_hrs_wks_admissible"
          (ewm.wks-kernel-admissible? ig? bm ms)
          ig? bm ms))
  (let ((rk (oracle-next! rng 4)) (b (oracle-next! rng 24)) (lm? (oracle-bool! rng)))
    (chk! "kont_eq_hrs_fp16_amx_admissible"
          (ewm.fp16-amx-speculative-admissible? rk b lm?)
          rk b lm?))
  (let ((p1 (oracle-next! rng 1100)) (p2 (oracle-next! rng 600)))
    (chk! "kont_eq_hrs_shannon_entropy_mbits"
          (ewm.shannon-entropy-mbits-from-probs p1 p2)
          p1 p2))
  (let ((rk  (oracle-next! rng 4)) (lh (oracle-next! rng 4200)) (ep (oracle-next! rng 1050))
        (oov (oracle-pick! rng '#(0 0 0 1 2 4)))
        (bk  (oracle-pick! rng '#(0 8192 16384 32768 65536 88064))))
    (chk! "kont_eq_hrs_shannon_frspec_k"
          (ewm.shannon-adaptive-frspec-k rk lh ep oov bk)
          rk lh ep oov bk))
  (let ((b   (oracle-next! rng 36)) (rk (oracle-next! rng 4)) (lhv (oracle-bool! rng))
        (lh  (oracle-next! rng 4200))
        (bp  (oracle-pick! rng '#(0 150 200 275 325 400 450 500))))
    (chk! "kont_eq_hrs_shannon_union_cap_pct"
          (ewm.shannon-roofline-union-cap-pct b rk lhv lh bp)
          b rk lhv lh bp))
  (let ((zm? (oracle-bool! rng))
        (cb  (oracle-pick! rng '#(1 2 4 8 16)))
        (mb  (oracle-pick! rng '#(4 8 16 32)))
        (ep  (oracle-next! rng 1000))
        (t8  (oracle-pick! rng '#(0 1100 1350 1600 1900)))
        (t16 (oracle-pick! rng '#(0 1500 1800 1950 2100 2600))))
    (chk! "kont_eq_hrs_shannon_promote_blk"
          (ewm.shannon-superwave-promote-block-size zm? cb mb ep t8 t16)
          zm? cb mb ep t8 t16)))

(register-lean-equivalence-suite! 'hardware-roofline 7 step-hardware-roofline-oracle!)

(def hardware-roofline-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle: Hardware Roofline & Shannon Breakthrough"
    (test-case "7 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available?) (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite! 'hardware-roofline 7 step-hardware-roofline-oracle! 10000)))))
