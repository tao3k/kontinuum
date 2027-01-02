;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for `Server.HttpPlane` `weave-spec-forest-risk-ingress`
;;; (`t/yanxu/Server/http-plane/weave-spec-forest-risk-http-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/weave-wavefront-fabric-ingress
        :tao3k/kontinuum/server/http-plane/weave-spec-forest-risk-ingress)

(export weave-spec-forest-risk-http-pbt-test)

(def (%mk-req kvs)
  (let ((h (make-hash-table)))
    (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) kvs)
    h))

(def weave-spec-forest-risk-http-pbt-test
  (test-suite "Server.HttpPlane weave-spec-forest-risk-ingress PBT"
    (test-case "Live HTTP weave_spec_tree_wave_lower via tail-chained wavefront ingress"
      (reset-http-weave-spec-forest-risk-metrics!)
      (let ((req (%mk-req '(("mode" . "weave_spec_tree_wave_lower")
                            ("backend" . "metal") ("wave_domain" . 1) ("dred_epoch" . 5)))))
        (let-values (((mode pl) (weave-wavefront-fabric-payload req)))
          (check mode => 'weave-spec-tree-wave-lower)
          (let ((meta (make-hash-table)))
            (let-values (((_txt finish _toks _bytes saved _m)
                          (execute-http-weave-wavefront-fabric-ingress! mode pl meta)))
              (check finish => "stop")
              (check (hash-ref meta "admitted" #f) => #t)
              (check (hash-ref meta "emitted_branches" 0) => 4)
              (check (hash-ref meta "pruned_refuted_branches" 0) => 2)
              (check (hash-ref meta "refuted_branch_waves_emitted" -1) => 0)
              (check (hash-ref meta "topo_order_violations" -1) => 0)
              (check (fl> (hash-ref meta "shannon_tree_gain" 0.0) 3.0) => #t)
              (check (fx> saved 0) => #t))))))

    (test-case "Live HTTP weave_spec_forest_risk_govern, 0-GPU premise short-circuit, and red-team blocks"
      (let* ((req-ok (%mk-req '(("mode" . "weave_spec_forest_risk_govern")
                                ("backend" . "metal") ("tenant_id" . "tenant-alpha")
                                ("wave_domain" . 1) ("min_dred_epoch" . 5) ("tau_cert_mnats" . 105))))
             (req-sc (%mk-req '(("mode" . "weave_spec_forest_risk_govern") ("premise_refuted" . #t))))
             (req-od (%mk-req '(("mode" . "weave_spec_forest_risk_govern") ("allow_risk_overdraft" . #t))))
             (req-xt (%mk-req '(("mode" . "weave_spec_forest_risk_govern") ("allow_cross_tenant_merge" . #t)))))
        (let-values (((m1 p1) (weave-wavefront-fabric-payload req-ok))
                     ((m2 p2) (weave-wavefront-fabric-payload req-sc))
                     ((m3 p3) (weave-wavefront-fabric-payload req-od))
                     ((m4 p4) (weave-wavefront-fabric-payload req-xt)))
          (check (weave-wavefront-fabric-zero-gpu-ready? m2 p2) => #t)
          (let ((meta1 (make-hash-table)) (meta2 (make-hash-table))
                (meta3 (make-hash-table)) (meta4 (make-hash-table)))
            (let-values (((_t1 f1 _k1 _b1 _s1 _m1) (execute-http-weave-wavefront-fabric-ingress! m1 p1 meta1))
                         ((_t2 f2 _k2 _b2 _s2 _m2) (execute-http-weave-wavefront-fabric-ingress! m2 p2 meta2))
                         ((_t3 f3 _k3 _b3 _s3 _m3) (execute-http-weave-wavefront-fabric-ingress! m3 p3 meta3))
                         ((_t4 f4 _k4 _b4 _s4 _m4) (execute-http-weave-wavefront-fabric-ingress! m4 p4 meta4)))
              (check f1 => "stop")
              (check (hash-ref meta1 "admitted" #f) => #t)
              (check (hash-ref meta1 "admitted_risk_mnats" -1) => 95)
              (check (hash-ref meta1 "remaining_risk_mnats" -1) => 10)
              (check (hash-ref meta1 "risk_ledger_conserved" #f) => #t)
              (check (hash-ref meta1 "exact_fallback_branches" -1) => 1)
              (check (hash-ref meta1 "cross_tenant_blocked" -1) => 1)
              (check (hash-ref meta1 "cross_tenant_branch_leaks" -1) => 0)
              (check (hash-ref meta1 "tb5_active_uc_qps" -1) => 10)
              (check (hash-ref meta1 "tb5_deflected_qps" -1) => 4)
              (check f2 => "premise_refuted_short_circuit")
              (check (hash-ref meta2 "premise_short_circuited" #f) => #t)
              (check f3 => "spec_forest_risk_governor_rejected")
              (check (hash-ref meta3 "verdict_tag" "") => "rejected-risk-budget-overdraft")
              (check f4 => "spec_forest_risk_governor_rejected")
              (check (hash-ref meta4 "verdict_tag" "") => "rejected-cross-tenant-branch-leak"))))))))
