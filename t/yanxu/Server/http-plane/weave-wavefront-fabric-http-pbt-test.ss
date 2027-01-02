;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme HTTP Wire Closure Test for `weave_wavefront_epilogue_lower` and
;;; `weave_wavefront_fabric_orchestrate` (`t/yanxu/Server/http-plane/weave-wavefront-fabric-http-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/weave-wavefront-fabric-ingress)

(export weave-wavefront-fabric-http-pbt-test)

(def (%h . kvs)
  (let ((t (make-hash-table)))
    (for-each (lambda (kv) (hash-put! t (car kv) (cdr kv))) kvs)
    t))

(def weave-wavefront-fabric-http-pbt-test
  (test-suite "weave-wavefront-fabric-http-pbt"

    (test-case "HTTP weave_wavefront_epilogue_lower admits 0B spill frame and rejects SRAM overflow"
      (reset-http-weave-wavefront-fabric-metrics!)
      (let* ((req-ok  (%h (cons "weave_wavefront_epilogue_lower"
                                (%h (cons "backend" "metal")
                                    (cons "wave_domain" 101)
                                    (cons "dred_epoch" 5)
                                    (cons "active_m_rows" 8)))))
             (req-bad (%h (cons "weave_wavefront_epilogue_lower"
                                (%h (cons "backend" "cuda")
                                    (cons "wave_domain" 102)
                                    (cons "dred_epoch" 5)
                                    (cons "active_m_rows" 8)
                                    (cons "hardware_sram_cap_bytes" 32768)))))
             (req-0g  (%h (cons "weave_wavefront_epilogue_lower"
                                (%h (cons "premise_refuted" #t))))))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-0g) => #t)
        (let-values (((txt fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-ok)))
          (check fr => "stop")
          (check (hash-ref meta "admitted") => #t)
          (check (hash-ref meta "interstage_hbm_spill_bytes") => 0)
          (check (hash-ref meta "sram_within_budget") => #t)
          (check (hash-ref meta "zero_ulp_parity_certified") => #t)
          (check (> (hash-ref meta "shannon_wavefront_gain") 3.0) => #t))
        (let-values (((_t fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-bad)))
          (check fr => "wavefront_epilogue_lowering_rejected")
          (check (hash-ref meta "admitted") => #f)
          (check (hash-ref meta "verdict_tag") => "rejected-sram-budget-overflow"))))

    (test-case "HTTP weave_wavefront_fabric_orchestrate promotes quiescently, degrades thermally, and rejects red-team attacks"
      (let* ((req-swap (%h (cons "weave_wavefront_fabric_orchestrate"
                                 (%h (cons "backend" "metal")
                                     (cons "tenant_id" "tenant-http")
                                     (cons "wave_domain" 201)
                                     (cons "min_dred_epoch" 5)
                                     (cons "active_m_rows" 16)
                                     (cons "node_temp_c" 70)
                                     (cons "hbm_used_pct" 55)
                                     (cons "inflight_waves" 0)
                                     (cons "tb5_requested_qps" 14)))))
             (req-s0   (%h (cons "weave_wavefront_fabric_orchestrate"
                                 (%h (cons "backend" "ascend")
                                     (cons "tenant_id" "tenant-http")
                                     (cons "wave_domain" 202)
                                     (cons "min_dred_epoch" 5)
                                     (cons "node_temp_c" 92)
                                     (cons "hbm_used_pct" 94)
                                     (cons "inflight_waves" 2)))))
             (req-z0   (%h (cons "weave_wavefront_fabric_orchestrate"
                                 (%h (cons "backend" "cuda")
                                     (cons "tenant_id" "tenant-http")
                                     (cons "allow_zone0_evict" #t)))))
             (req-mid  (%h (cons "weave_wavefront_fabric_orchestrate"
                                 (%h (cons "backend" "metal")
                                     (cons "tenant_id" "tenant-http")
                                     (cons "inflight_waves" 3)
                                     (cons "force_midwave_swap" #t)))))
             (req-0g   (%h (cons "weave_wavefront_fabric_orchestrate"
                                 (%h (cons "premise_refuted" #t))))))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-0g) => #t)
        (let-values (((_t fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-swap)))
          (check fr => "stop")
          (check (hash-ref meta "admitted") => #t)
          (check (hash-ref meta "quiescent_swap_executed") => #t)
          (check (hash-ref meta "midwave_torn_reads") => 0)
          (check (hash-ref meta "tb5_active_uc_qps") => 10)
          (check (hash-ref meta "tb5_deflected_qps") => 4)
          (check (hash-ref meta "honest_false_slashes") => 0)
          (check (> (hash-ref meta "shannon_orchestrator_gain") 4.0) => #t))
        (let-values (((_t fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-s0)))
          (check fr => "stop")
          (check (hash-ref meta "admitted") => #t)
          (check (hash-ref meta "effective_tier") => "S0")
          (check (hash-ref meta "tier_downgraded") => #t)
          (check (hash-ref meta "zone0_local_pin_preserved") => #t)
          (check (hash-ref meta "quiescent_swap_executed") => #f)
          (check (hash-ref meta "midwave_torn_reads") => 0))
        (let-values (((_t fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-z0)))
          (check fr => "wavefront_fabric_orchestrator_rejected")
          (check (hash-ref meta "verdict_tag") => "rejected-zone0-eviction-forbidden"))
        (let-values (((_t fr _nt _wb _sb meta) (execute-http-jepa-cluster-ingress! req-mid)))
          (check fr => "wavefront_fabric_orchestrator_rejected")
          (check (hash-ref meta "verdict_tag") => "rejected-midwave-torn-swap"))))))
