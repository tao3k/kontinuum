;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Integration Suite for Async Single-Writer Strided Cold-Expert Trim
;;; (`AFG-1`, `AFG-2`) and Canonical Single-Step FNV-64 DAG Digest Parity (`AFG-4`).

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
                 dag-desc-compute-digest-fields)
        (only-in :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
                 compile-scheme-dag validate-lowered-dag scheme-dag-digest-fnv64
                 lowered-dag-digest lowered-dag-flags
                 lowered-dag-cpu-gqa-min-ops lowered-dag-cpu-mla-min-ops
                 lowered-dag-cpu-ssm-min-ops lowered-dag-metal-moe-4sg-min-batch
                 lowered-dag-metal-moe-4sg-min-dim lowered-dag-metal-moe-rms-min-batch
                 lowered-dag-metal-fused-swiglu-max-b lowered-dag-metal-multi-proj-max-b
                 lowered-dag-cuda-graph-max-batch
                 +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+)
        (only-in :tao3k/kontinuum/runtime/inference-engine/plan-policy
                 dag-desc-make dag-desc-validate? dag-desc-compute-digest)
        (only-in :tao3k/kontinuum/runtime/wavefront/layer-residency-pipeline
                 layer-prefetch-actor-create layer-prefetch-actor-close!
                 layer-prefetch-actor-stats)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export async-cold-trim-and-dag-digest-pbt-test)

(def (%make-synth-spans (n : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1)
          (cons (vector (string-append "/tmp/synth_moe_" (number->string i) ".gguf")
                        (* i 1048576)
                        (* 4 1048576))
                acc)))))

(def async-cold-trim-and-dag-digest-pbt-test
  (test-suite "AFG-1/2/4: Async Single-Writer Strided Cold-Expert Trim & Canonical DAG FNV-64 Parity"

    (test-case "AFG-1: Calm async dispatch vs strict sync urgent escalation under pressure or soft-cap"
      ;; Base action 0 or invalid always stays 0
      (check (qsm.cold-expert-trim-dispatch-mode 0 #t 0 1024 3072) => 0)
      (check (qsm.cold-expert-trim-dispatch-mode 3 #t 0 1024 3072) => 0)
      ;; Calm + async actor -> 3 (0 ms blocking); calm without actor -> 1 (sync normal)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #t 0 1200 3072) => 3)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #f 0 1200 3072) => 1)
      ;; Urgent escalation: base=2, vm_pressure>=1, or rss>=soft_cap ALWAYS -> 2 (never deferred async!)
      (check (qsm.cold-expert-trim-dispatch-mode 2 #t 0 1200 3072) => 2)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #t 1 1200 3072) => 2)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #t 2 1200 3072) => 2)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #t 0 3072 3072) => 2)
      (check (qsm.cold-expert-trim-dispatch-mode 1 #t 0 4096 3072) => 2))

    (test-case "AFG-2: Rotating stride partition covers 100% of MoE spans across k harvests with zero orphans"
      (for-each
        (lambda (n)
          (for-each
            (lambda (k)
              (let ((spans (%make-synth-spans n))
                    (seen  (make-hash-table)))
                ;; Urgent ALWAYS covers 100%
                (check (qsm.cold-expert-stride-selected-count n k 0 #t) => n)
                (check (length (qsm.cold-expert-stride-select-spans spans k 0 #t)) => n)
                ;; Full cycle [0..k-1] visits every span exactly once
                (let lp ((p 0) (total 0))
                  (if (fx>= p k)
                    (begin
                      (check total => n)
                      (check (hash-length seen) => n))
                    (let* ((sub (qsm.cold-expert-stride-select-spans spans k p #f))
                           (cnt (qsm.cold-expert-stride-selected-count n k p #f)))
                      (check (length sub) => cnt)
                      (when (and (fx>= k 2) (fx<= k n))
                        (check (fx< cnt n) => #t))
                      (for-each (lambda (sp) (hash-put! seen (vector-ref sp 0) #t)) sub)
                      (lp (fx+ p 1) (fx+ total cnt)))))))
            '(1 2 3 4 5 8)))
        '(1 7 16 60 64)))

    (test-case "AFG-1+2 Live Actor: Async single-writer cold-expert trim drains cleanly and escalates sync under VM pressure"
      (let* ((actor   (layer-prefetch-actor-create))
             (spans   (%make-synth-spans 12))
             (ev-seen (make-atomic-box '()))
             (rss-b   (make-atomic-fxbox 1400))
             (pr-b    (make-atomic-fxbox 0))
             (gov     (qsm.create-cold-expert-trim-governor
                        #f
                        trim-cadence: 1
                        rss-soft-cap-mib: 3072
                        stride-k: 3
                        prefetch-actor: actor
                        expert-spans: spans
                        rss-mib-fn: (lambda () (atomic-fxbox-ref rss-b (memory-order acquire)))
                        vm-pressure-fn: (lambda () (atomic-fxbox-ref pr-b (memory-order acquire)))
                        evict-range-fn:
                          (lambda (path _off _nb)
                            (let lp ()
                              (let* ((cur (atomic-box-ref ev-seen (memory-order acquire)))
                                     (nxt (cons path cur)))
                                (unless (eq? (atomic-box-compare-and-swap! ev-seen cur nxt (memory-order acquire-release)) cur)
                                  (lp))))
                            0))))
        (unwind-protect
          (begin
            ;; 3 calm harvests cover all 12 spans asynchronously (4 each, action-code = 3)
            (let ((r0 (qsm.cold-expert-trim-governor-after-harvest! gov))
                  (r1 (qsm.cold-expert-trim-governor-after-harvest! gov))
                  (r2 (qsm.cold-expert-trim-governor-after-harvest! gov)))
              (check (qsm.cold-expert-trim-report-action-code r0) => 3)
              (check (qsm.cold-expert-trim-report-spans-evicted r0) => 4)
              (check (qsm.cold-expert-trim-report-action-code r1) => 3)
              (check (qsm.cold-expert-trim-report-spans-evicted r1) => 4)
              (check (qsm.cold-expert-trim-report-action-code r2) => 3)
              (check (qsm.cold-expert-trim-report-spans-evicted r2) => 4))
            (qsm.cold-expert-trim-governor-drain! gov)
            (let ((uniq (make-hash-table)))
              (for-each (lambda (p) (hash-put! uniq p #t))
                        (atomic-box-ref ev-seen (memory-order acquire)))
              (check (hash-length uniq) => 12))
            ;; Under VM pressure=1, IMMEDIATELY escalates to sync urgent (action=2) evicting ALL 12 spans!
            (atomic-fxbox-set! pr-b 1 (memory-order release))
            (let ((r-urg (qsm.cold-expert-trim-governor-after-harvest! gov)))
              (check (qsm.cold-expert-trim-report-action-code r-urg) => 2)
              (check (qsm.cold-expert-trim-report-spans-evicted r-urg) => 12))
            (let ((st (qsm.cold-expert-trim-governor-stats gov)))
              (check (cdr (assq 'async-trims st)) => 3)
              (check (cdr (assq 'sync-trims st)) => 1)
              (check (cdr (assq 'urgent-trims st)) => 1)
              (check (cdr (assq 'spans-evicted st)) => 24)
              (check (cdr (assq 'stride-k st)) => 3)
              (check (cdr (assq 'has-async-actor st)) => #t)))
          (layer-prefetch-actor-close! actor))))

    (test-case "AFG-4: Bit-exact single-step FNV-64 DAG digest parity across dag-lowerer, platform-catalog, and plan-policy"
      (for-each
        (lambda (cfg)
          (let* ((bk     (car cfg))
                 (audit? (cadr cfg))
                 (ridge  (caddr cfg))
                 (reg    (cadddr cfg))
                 (dag    (compile-scheme-dag bk audit? ridge 1 reg 'gqa-dense 4 #f '()))
                 (fl     (lowered-dag-flags dag))
                 (dig    (lowered-dag-digest dag))
                 (cdig   (dag-desc-compute-digest-fields
                           fl
                           (lowered-dag-cpu-gqa-min-ops dag)
                           (lowered-dag-cpu-mla-min-ops dag)
                           (lowered-dag-cpu-ssm-min-ops dag)
                           (lowered-dag-metal-moe-4sg-min-batch dag)
                           (lowered-dag-metal-moe-4sg-min-dim dag)
                           (lowered-dag-metal-moe-rms-min-batch dag)
                           (lowered-dag-metal-fused-swiglu-max-b dag)
                           (lowered-dag-metal-multi-proj-max-b dag)
                           (lowered-dag-cuda-graph-max-batch dag)))
                 (desc   (dag-desc-make
                           dig fl
                           (lowered-dag-cpu-gqa-min-ops dag)
                           (lowered-dag-cpu-mla-min-ops dag)
                           (lowered-dag-cpu-ssm-min-ops dag)
                           (lowered-dag-metal-moe-4sg-min-batch dag)
                           (lowered-dag-metal-moe-4sg-min-dim dag)
                           (lowered-dag-metal-moe-rms-min-batch dag)
                           (lowered-dag-metal-fused-swiglu-max-b dag)
                           (lowered-dag-metal-multi-proj-max-b dag)
                           (lowered-dag-cuda-graph-max-batch dag)
                           1)))
            (check (validate-lowered-dag dag audit?) => 'ok)
            (check (= dig cdig) => #t)
            (check (= (dag-desc-compute-digest desc) dig) => #t)
            (check (dag-desc-validate? desc (if audit? 1 0)) => #t)
            (check (qsm.dag-desc-digest-match-admitted?
                     dig cdig fl +dag-known-flags-mask+ +dag-require-0ulp+
                     +dag-fast-only-flags-mask+ audit?)
                   => #t)
            ;; Forged digest fails closed
            (check (qsm.dag-desc-digest-match-admitted?
                     (bitwise-xor dig 1) cdig fl +dag-known-flags-mask+ +dag-require-0ulp+
                     +dag-fast-only-flags-mask+ audit?)
                   => #f)))
        '((apple-metal #t 16 mixed)
          (apple-metal #t 16 decode)
          (apple-metal #f 16 prefill)
          (cpu-c11     #t 12 mixed)
          (cuda-sm90   #t 32 decode))))))
