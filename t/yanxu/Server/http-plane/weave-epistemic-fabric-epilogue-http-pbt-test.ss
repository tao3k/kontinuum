;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live HTTP-Plane Integration PBT for `weave_vocab_centroid_epilogue` and
;;; `weave_tri_fabric_scheduler` (`< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/weave-epistemic-fabric-epilogue-ingress)

(export weave-epistemic-fabric-epilogue-http-pbt-test)

(def (%ht . kvs)
  (let ((h (make-hash-table)))
    (let lp ((xs kvs))
      (unless (null? xs)
        (hash-put! h (car xs) (cadr xs))
        (lp (cddr xs))))
    h))

(def weave-epistemic-fabric-epilogue-http-pbt-test
  (test-suite "Server.HttpPlane WEAVE Vocab Centroid Epilogue & Tri-Fabric Scheduler HTTP PBT"

    (test-case "HTTP weave_vocab_centroid_epilogue hot-hit, rare cold escape, DFA 0-LMHead, and fail-closed red-team"
      (reset-http-weave-epistemic-fabric-epilogue-metrics!)
      ;; 1) Premise-refuted 0-GPU short-circuit
      (let ((req-sc (%ht "mode" "weave_vocab_centroid_epilogue" "premise_refuted" #t)))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-sc) => #t)
        (let-values (((_t fr _tok _w _s meta)
                      (execute-http-jepa-cluster-ingress! req-sc)))
          (check fr => "premise_refuted_short_circuit")
          (check (hash-get meta "premise_short_circuited") => #t)))

      ;; 2) Hot-hit 0-ULP pruning
      (let-values (((_t fr _tok _w _s meta)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_vocab_centroid_epilogue"
                           "backend" "metal" "wave_domain" 801 "dred_epoch" 4
                           "active_m_rows" 1 "query_mode" "hot_hit"))))
        (check fr => "stop")
        (check (hash-get meta "admitted") => #t)
        (check (hash-get meta "zero_ulp_argmax_verified") => #t)
        (check (hash-get meta "epilogue_mode") => "maxwell-demon-hot-hit")
        (check (hash-get meta "cold_clusters_scanned") => 0)
        (check (fl> (hash-get meta "shannon_epilogue_gain") 3.0) => #t))

      ;; 3) Rare cold-cluster narrow-margin escape (0-ULP exact match with full scan)
      (let-values (((_t fr _tok _w _s meta)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_vocab_centroid_epilogue"
                           "backend" "cuda" "wave_domain" 801 "dred_epoch" 4
                           "active_m_rows" 16 "query_mode" "rare_cold_escape"))))
        (check fr => "stop")
        (check (hash-get meta "admitted") => #t)
        (check (hash-get meta "zero_ulp_argmax_verified") => #t)
        (check (hash-get meta "epilogue_mode") => "cold-cluster-escape")
        (check (fx> (hash-get meta "cold_clusters_pruned") 0) => #t)
        (check (fx> (hash-get meta "cold_clusters_scanned") 0) => #t))

      ;; 4) DFA forced 4-token 0-LMHead span coalescing
      (let-values (((_t fr _tok _w _s meta)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_vocab_centroid_epilogue"
                           "backend" "ascend" "wave_domain" 801 "dred_epoch" 4
                           "dfa_forced_span_tokens" 4))))
        (check fr => "stop")
        (check (hash-get meta "admitted") => #t)
        (check (hash-get meta "epilogue_mode") => "dfa-zero-lmhead-coalesced")
        (check (hash-get meta "rows_evaluated") => 0)
        (check (fl> (hash-get meta "shannon_epilogue_gain") 100.0) => #t))

      ;; 5) Red-team: uncertified outward rounding & 1-bit tamper MUST fail closed
      (let-values (((_t fr1 _tok1 _w1 _s1 m1)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_vocab_centroid_epilogue"
                           "outward_rounding_certified" #f)))
                   ((_t2 fr2 _tok2 _w2 _s2 m2)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_vocab_centroid_epilogue"
                           "tamper_winner_bit" #t))))
        (check fr1 => "vocab_centroid_epilogue_rejected")
        (check (hash-get m1 "admitted") => #f)
        (check fr2 => "vocab_centroid_epilogue_rejected")
        (check (hash-get m2 "admitted") => #f)))

    (test-case "HTTP weave_tri_fabric_scheduler TB5 <=10-QP deflection, RoCEv2/HIXL, honest tie quarantine, and Byzantine slash"
      (let-values (((_t fr _tok _w _s meta)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_tri_fabric_scheduler"
                           "tenant_id" "tenant-omega" "wave_domain" 901 "min_dred_epoch" 5
                           "tb5_burst_qps" 14 "include_honest_tie" #t
                           "include_byzantine_peer" #t "include_cross_tenant" #t))))
        (check fr => "stop")
        (check (hash-get meta "admitted") => #t)
        (check (hash-get meta "tb5_active_uc_qps") => 10)
        (check (hash-get meta "tb5_deflected_qps") => 4)
        (check (hash-get meta "tb5_qp_cap_respected") => #t)
        (check (hash-get meta "two_sort_strictly_dominant") => #t)
        (check (hash-get meta "honest_tie_quarantined_count") => 1)
        (check (hash-get meta "honest_false_slashes") => 0)
        (check (hash-get meta "byzantine_slashed_count") => 1)
        (check (hash-get meta "tenant_or_epoch_blocked_count") => 1)
        (check (hash-get meta "vocab_epilogue_verified") => #t)
        (check (fl> (hash-get meta "shannon_fabric_gain") 10.0) => #t))

      ;; Premise-refuted 0-GPU short-circuit on tri-fabric scheduler
      (let-values (((_t fr _tok _w _s meta)
                    (execute-http-jepa-cluster-ingress!
                      (%ht "mode" "weave_tri_fabric_scheduler" "premise_refuted" #t))))
        (check fr => "premise_refuted_short_circuit")
        (check (hash-get meta "premise_short_circuited") => #t)))))
