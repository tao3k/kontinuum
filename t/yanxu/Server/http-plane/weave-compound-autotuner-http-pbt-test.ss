;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme HTTP Wire Closure Test for `weave_superblock_tape_bridge` and
;;; `weave_compound_shannon_autotune` via `O(1)` `weave-mode-dispatch-registry`
;;; (`t/yanxu/Server/http-plane/weave-compound-autotuner-http-pbt-test.ss`, `< 400 LOC`).

(import :std/test
        :tao3k/kontinuum/server/http-plane/jepa-cluster-ingress
        :tao3k/kontinuum/server/http-plane/weave-mode-dispatch-registry
        :tao3k/kontinuum/server/http-plane/weave-compound-autotuner-ingress)

(export weave-compound-autotuner-http-pbt-test)

(def (%h . kvs)
  (let ((t (make-hash-table)))
    (for-each (lambda (kv) (hash-put! t (car kv) (cdr kv))) kvs)
    t))

(def weave-compound-autotuner-http-pbt-test
  (test-suite "Server.HttpPlane weave-compound-autotuner-ingress O(1) Registry PBT"
    (test-case "O(1) registry routes weave_superblock_tape_bridge through jepa-cluster-ingress with 0 prior ingress edits"
      (reset-http-weave-dispatch-registry-metrics!)
      (reset-http-weave-compound-autotuner-metrics!)
      (check (http-weave-mode-registered? 'weave-superblock-tape-binding) => #t)
      (check (http-weave-mode-registered? 'weave-compound-shannon-autotune) => #t)
      (let* ((req-ok  (%h (cons "weave_superblock_tape_bridge"
                                (%h (cons "backend" "metal") (cons "wave_domain" 1) (cons "dred_epoch" 5)))))
             (req-mcb (%h (cons "weave_superblock_tape_bridge"
                                (%h (cons "backend" "metal") (cons "requested_command_buffers" 3)))))
             (req-0g  (%h (cons "weave_superblock_tape_bridge"
                                (%h (cons "premise_refuted" #t))))))
        (check (jepa-cluster-ingress-request-enabled? req-ok) => #t)
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-0g) => #t)
        (let-values (((_t1 f1 _k1 wb1 sav1 m1) (execute-http-jepa-cluster-ingress! req-ok))
                     ((_t2 f2 _k2 _w2 _s2  m2) (execute-http-jepa-cluster-ingress! req-mcb)))
          (check f1 => "stop")
          (check wb1 => 768)
          (check (fx> sav1 0) => #t)
          (check (hash-ref m1 "admitted" #f) => #t)
          (check (hash-ref m1 "command_buffers_emitted" 0) => 1)
          (check (hash-ref m1 "host_sync_barriers" -1) => 0)
          (check (hash-ref m1 "tape_byte_length" 0) => 768)
          (check (fl> (hash-ref m1 "shannon_tape_gain" 0.0) 3.5) => #t)
          (check f2 => "superblock_tape_bridge_rejected")
          (check (hash-ref m2 "verdict_tag" "") => "rejected-multi-cb-split"))))

    (test-case "O(1) registry routes weave_compound_shannon_autotune: >35x compound gain, exact fallback, and spoof block"
      (let* ((req-lo (%h (cons "weave_compound_shannon_autotune"
                               (%h (cons "backend" "metal") (cons "tenant_id" "tenant-alpha")
                                   (cons "observed_entropy_mbits" 1400) (cons "confidence_margin_ppm" 320000)
                                   (cons "tau_cert_mnats" 120)))))
             (req-hi (%h (cons "weave_compound_shannon_autotune"
                               (%h (cons "backend" "metal") (cons "tenant_id" "tenant-alpha")
                                   (cons "observed_entropy_mbits" 6500) (cons "confidence_margin_ppm" 20000)
                                   (cons "tau_cert_mnats" 120)))))
             (req-sp (%h (cons "weave_compound_shannon_autotune"
                               (%h (cons "sub_shannon_spoof_claim" #t)))))
             (req-sc (%h (cons "weave_compound_shannon_autotune"
                               (%h (cons "premise_refuted" #t))))))
        (check (probe-http-jepa-cluster-zero-gpu-ready? req-sc) => #t)
        (let-values (((_t1 f1 _k1 _w1 _s1 m1) (execute-http-jepa-cluster-ingress! req-lo))
                     ((_t2 f2 _k2 _w2 _s2 m2) (execute-http-jepa-cluster-ingress! req-hi))
                     ((_t3 f3 _k3 _w3 _s3 m3) (execute-http-jepa-cluster-ingress! req-sp))
                     ((_t4 f4 _k4 _w4 _s4 m4) (execute-http-jepa-cluster-ingress! req-sc)))
          (check f1 => "stop")
          (check (hash-ref m1 "admitted" #f) => #t)
          (check (hash-ref m1 "cegar_bitplane_regime" "") => "msb-8bit-cegar")
          (check (hash-ref m1 "risk_ledger_conserved" #f) => #t)
          (check (fl> (hash-ref m1 "compound_shannon_gain" 0.0) 35.0) => #t)
          (check f2 => "stop")
          (check (hash-ref m2 "cegar_bitplane_regime" "") => "exact-full-32bit")
          (check (hash-ref m2 "exact_lossless_fallback" #f) => #t)
          (check f3 => "compound_shannon_autotuner_rejected")
          (check (hash-ref m3 "verdict_tag" "") => "rejected-sub-shannon-telemetry-spoof")
          (check f4 => "premise_refuted_short_circuit")
          (check (hash-ref m4 "premise_short_circuited" #f) => #t)
          (let ((rm (http-weave-dispatch-registry-metrics)))
            (check (fx>= (cdr (assq 'o1-dispatches rm)) 6) => #t)))))))
