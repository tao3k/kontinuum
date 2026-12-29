;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme HTTP Wire Closure Test for `weave_multilayer_superblock_stitch` and
;;; `weave_declarative_policy_pipeline` via `1-Hop O(1)` `weave-mode-dispatch-registry`
;;; (`t/yanxu/Server/http-plane/weave-policy-pipeline-http-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
        :tao3k/kontinuum/server/http-plane/weave-policy-pipeline-ingress)

(export weave-policy-pipeline-http-pbt-test)

(def (%h . kvs)
  (let ((t (make-hash-table)))
    (for-each (lambda (kv) (hash-put! t (car kv) (cdr kv))) kvs)
    t))

(def weave-policy-pipeline-http-pbt-test
  (test-suite "Server.HttpPlane weave-policy-pipeline-ingress 1-Hop O(1) Registry PBT"
    (test-case "1-Hop O(1) registry routes weave_multilayer_superblock_stitch with 0 edits to jepa-cluster-ingress"
      (reset-http-weave-dispatch-registry-metrics!)
      (reset-http-weave-policy-pipeline-metrics!)
      (check (http-weave-mode-registered? 'weave-multilayer-superblock-stitch) => #t)
      (check (http-weave-mode-registered? 'weave-declarative-policy-pipeline) => #t)
      (let* ((req-ok  (%h (cons "weave_multilayer_superblock_stitch"
                                (%h (cons "backend" "metal") (cons "layer_count" 4)))))
             (req-bnc (%h (cons "weave_multilayer_superblock_stitch"
                                (%h (cons "backend" "metal") (cons "requested_interlayer_bounces" 1)))))
             (req-0g  (%h (cons "weave_multilayer_superblock_stitch"
                                (%h (cons "premise_refuted" #t))))))
        (check (jepa-cluster-ingress-request-enabled? req-ok) => #t)
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-0g) => #t)
        (let-values (((_t1 f1 _k1 wb1 _s1 m1) (execute-http-jepa-cluster-ingress! req-ok))
                     ((_t2 f2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req-bnc)))
          (check f1 => "stop")
          (check wb1 => 2304)
          (check (hash-ref m1 "admitted" #f) => #t)
          (check (hash-ref m1 "stitched_layers" 0) => 4)
          (check (hash-ref m1 "command_buffers_emitted" 0) => 1)
          (check (hash-ref m1 "interlayer_host_bounces" -1) => 0)
          (check (hash-ref m1 "slice_exit_flush_emitted" #f) => #t)
          (check (fl> (hash-ref m1 "shannon_multilayer_tape_gain" 0.0) 5.0) => #t)
          (check f2 => "multilayer_superblock_stitcher_rejected")
          (check (hash-ref m2 "verdict_tag" "") => "rejected-interlayer-host-bounce"))))

    (test-case "1-Hop O(1) registry routes weave_declarative_policy_pipeline: >55x gain, monotone tightening & stage order gate"
      (let* ((req-ok  (%h (cons "weave_declarative_policy_pipeline"
                                (%h (cons "backend" "metal") (cons "layer_count" 4)
                                    (cons "post_wave_residual_drift_ppm" 20) (cons "residual_guard_ppm" 200)))))
             (req-tgt (%h (cons "weave_declarative_policy_pipeline"
                                (%h (cons "backend" "metal") (cons "layer_count" 4)
                                    (cons "post_wave_residual_drift_ppm" 230) (cons "residual_guard_ppm" 200)))))
             (req-ord (%h (cons "weave_declarative_policy_pipeline"
                                (%h (cons "inject_nonmonotone_stages" #t)))))
             (req-sc  (%h (cons "weave_declarative_policy_pipeline"
                                (%h (cons "premise_refuted" #t))))))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-sc) => #t)
        (let-values (((_t1 f1 _k1 _w1 _s1 m1) (execute-http-jepa-cluster-ingress! req-ok))
                     ((_t2 f2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req-tgt))
                     ((_t3 f3 _k3 _w3 _s3 m3) (execute-http-jepa-cluster-ingress! req-ord))
                     ((_t4 f4 _k4 _w4 _s4 m4) (execute-http-jepa-cluster-ingress! req-sc)))
          (check f1 => "stop")
          (check (hash-ref m1 "admitted" #f) => #t)
          (check (hash-ref m1 "effective_bitplane_regime" "") => "msb-8bit-cegar")
          (check (hash-ref m1 "risk_ledger_conserved" #f) => #t)
          (check (fl> (hash-ref m1 "pipeline_compound_shannon_gain" 0.0) 55.0) => #t)
          (check f2 => "stop")
          (check (hash-ref m2 "residual_tightened" #f) => #t)
          (check (hash-ref m2 "effective_bitplane_regime" "") => "exact-full-32bit")
          (check f3 => "declarative_policy_pipeline_rejected")
          (check (hash-ref m3 "verdict_tag" "") => "rejected-nonmonotone-or-incomplete-stage-pipeline")
          (check f4 => "premise_refuted_short_circuit")
          (let ((rm (http-weave-dispatch-registry-metrics)))
            (check (fx>= (cdr (assq 'o1-dispatches rm)) 6) => #t)))))))
