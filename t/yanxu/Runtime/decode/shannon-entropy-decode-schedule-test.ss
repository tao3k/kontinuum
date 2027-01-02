;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Regression Suite for Shannon Predictive Entropy-Governed Decode
;;; & Speculative Scheduling Closure:
;;;   1. `decode-backend` 8-slot layout (zero reduced-K `self-draft-fn` tombstone)
;;;      + live `EntropyTreeGovernor.` BPAT wave accounting inside `decode-engine-run!`
;;;   2. Cold-probe negative-ROI collapse to `B* = 1` via `entropy-governor-admit-cold-probe?`
;;;   3. Fail-closed provider registry rejecting purged `'external` & `'topk-tree` kinds
;;;      + zero dead `topk_tree_hits` / `adaptive_k1_waves` / `adaptive_branch_waves` metrics
;;;   4. `mode-selector` Maxwell's Demon throttle telemetry (`maxwell_throttles`) &
;;;      permanent excision of dead roofline `+mode-ridge-cap+`.

(import :std/test
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-draft-engine
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :std/sync/atomic)

(export shannon-entropy-decode-schedule-test)

(def (%make-cyclic-backend prompt-len)
  (let* ((pos-b  (make-atomic-box prompt-len))
         (oracle (lambda (p)
                   (if (= (modulo p 11) 0)
                     (+ 100 (modulo (* p 7) 17))
                     (list-ref '(10 20 30 40 50) (modulo p 5))))))
    (values
      (make-decode-backend
        (lambda (_tok _temp _seed)
          (let* ((p (atomic-box-ref pos-b))
                 (nxt (oracle p)))
            (atomic-box-set! pos-b (+ p 1))
            (values nxt 0)))
        (lambda (toks-s32 n _temp _seed out-s32)
          (let ((saved-pos (atomic-box-ref pos-b)))
            (let lp ((i 0))
              (if (>= i n)
                (begin (atomic-box-set! pos-b (+ saved-pos n)) (values n 0))
                (let ((pred (oracle (+ saved-pos i))))
                  (s32vector-set! out-s32 i pred)
                  (if (and (< (+ i 1) n) (= pred (s32vector-ref toks-s32 (+ i 1))))
                    (lp (+ i 1))
                    (let ((n-acc (+ i 1)))
                      (atomic-box-set! pos-b (+ saved-pos n-acc))
                      (values n-acc 0))))))))
        #f #f #f
        (lambda () (atomic-box-ref pos-b))
        (lambda () 256)
        '(2))
      (lambda () (atomic-box-ref pos-b)))))

(def shannon-entropy-decode-schedule-test
  (test-suite "Shannon Entropy-Governed Decode & Schedule Closure"

    (test-case "1. Live EntropyTreeGovernor BPAT accounting matches executed waves across strategies"
      (let ((prompt '(10 20 30 40 50 10 20 30 40 50)))
        (for-each
          (lambda (strat-name)
            (let-values (((bk _pos-fn) (%make-cyclic-backend (length prompt))))
              (let* ((eng (make-decode-engine strat-name bk))
                     (gov (decode-engine-entropy-governor eng))
                     (tel (decode-engine-run! eng 50 prompt 28 0.0 42))
                     (st  (decode-engine-bpat-stats eng)))
                (check (entropy-tree-governor? gov) => #t)
                (check (decode-telemetry-tokens-emitted tel) => 28)
                (check (entropy-tree-governor-waves-observed gov) => (decode-telemetry-waves tel))
                (check (>= (entropy-tree-governor-total-acc-toks gov) 28) => #t)
                (check (> (entropy-governor-bpat-bytes gov) 0.0) => #t)
                (check (cdr (assq 'waves-observed st)) => (decode-telemetry-waves tel))
                ;; Reset clears governor wave telemetry cleanly.
                (decode-engine-reset! eng prompt)
                (check (entropy-tree-governor-waves-observed gov) => 0))))
          '("b1-baseline" "entropy-cascaded" "lossless-spec" "mtp-hybrid" "tree-spec"))))

    (test-case "2. Cold-probe negative-ROI gating rejects unprofitable cold short-match probes"
      (let ((gov (create-entropy-tree-governor)))
        (set! (entropy-tree-governor-kappa-ewma gov) 0.65)
        ;; Cold 2-gram probe at width 8 cannot beat tau(8) under calibrated kappa=0.65 -> rejected!
        (check (entropy-governor-admit-cold-probe? gov 2 8 #f #f) => #f)
        ;; Once hot-streak is established or match-len >= 3 -> admitted!
        (check (entropy-governor-admit-cold-probe? gov 2 8 #t #f) => #t)
        (check (entropy-governor-admit-cold-probe? gov 3 8 #f #f) => #t)))

    (test-case "3. Fail-closed provider registry rejects purged 'external and 'topk-tree kinds"
      (let* ((coord (create-speculative-draft-coordinator))
             (noop  (lambda (_s _r _p _mw _mb _f) (values 0 0)))
             (p-ext (make-draft-provider 'bad-ext 'external noop))
             (p-tk  (make-draft-provider 'bad-tk  'topk-tree noop))
             (p-ok  (make-draft-provider 'good-e3 'eagle3 noop)))
        (check (spec-draft-register-endogenous-provider! coord p-ext) => 0)
        (check (spec-draft-register-endogenous-provider! coord p-tk) => 0)
        (check (spec-draft-provider-gen coord) => 0)
        (check (spec-draft-active-endogenous-provider coord) => #f)
        ;; Valid endogenous kind registers cleanly and advances generation.
        (check (spec-draft-register-endogenous-provider! coord p-ok) => 1)
        (check (draft-provider-id (spec-draft-active-endogenous-provider coord)) => 'good-e3)
        ;; Dead purged telemetry keys are permanently excised.
        (let ((tel (spec-draft-telemetry coord)))
          (check (hash-key? tel "topk_tree_hits") => #f)
          (check (hash-key? tel "adaptive_k1_waves") => #f)
          (check (hash-key? tel "adaptive_branch_waves") => #f)
          (check (hash-key? tel "endogenous_hits") => #t)
          (check (hash-key? tel "root_only_fallbacks") => #t))
        (spec-draft-coordinator-close! coord)))

    (test-case "4. Mode-selector exposes Maxwell's Demon throttle counter and clean reset"
      (reset-mode-selector-stats!)
      (let ((m (mode-selector-metrics)))
        (check (hash-key? m "maxwell_throttles") => #t)
        (check (hash-get m "maxwell_throttles") => 0)))))
