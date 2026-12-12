;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Implementation Objects for `runtime/decode/` (`runtime/decode/objects.ss`).

(import :tao3k/kontinuum/std/algorithms/spec-roofline
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        "types.ss"
        "engine.ss"
        "features/epistemic-orchestrator/engine.ss")

(export
  registered-decode-strategies
  resolve-decode-strategy
  estimate-decode-roofline
  select-optimal-gamma
  required-tau-for-tps
  +hw-spec-gemma4-26b+
  +hw-spec-qwen4-35b+
  run-decode-lossless-parity-check
  EpistemicDecodeOrchestrator.
  make-default-epistemic-hooks
  margin-certified-depth-exit-admissible?
  epistemic-decode-run!)

;; Built-in deterministic mock-oracle 0-ULP parity self-check:
;; Verifies that ANY lossless strategy emits bit-identical tokens to `b1-baseline`
;; while maintaining exact KV/recurrent-state position across both full-accept and
;; partial-accept rollback waves!
(def (run-decode-lossless-parity-check (strategy-name : :string) (max-tokens 32))
  (let* ((prompt '(10 20 30 40 50 10 20 30 40 50))
         ;; Deterministic cyclic-plus-branching oracle so suffix drafter hits BOTH
         ;; full-accept waves AND partial-accept rollback waves!
         (oracle (lambda (pos)
                   (if (= (modulo pos 11) 0)
                     (+ 100 (modulo (* pos 7) 17))
                     (list-ref '(10 20 30 40 50) (modulo pos 5)))))
         (make-mock-bk
          (lambda ()
            (let ((pos (length prompt))
                  (recur-ok #t))
              (values
               (make-decode-backend
                ;; step-fn
                (lambda (_tok _temp _seed)
                  (let ((nxt (oracle pos)))
                    (set! pos (+ pos 1))
                    (values nxt 0)))
                ;; verify-batch-fn (exact mirror of kont_mtl_graph_verify_batch + Quint spec!)
                (lambda (toks-s32 n _temp _seed out-s32)
                  (let ((saved-pos pos))
                    (let lp ((i 0))
                      (if (>= i n)
                        (begin (set! pos (+ saved-pos n)) (values n 0))
                        (let ((pred (oracle (+ saved-pos i))))
                          (s32vector-set! out-s32 i pred)
                          (if (and (< (+ i 1) n) (= pred (s32vector-ref toks-s32 (+ i 1))))
                            (lp (+ i 1))
                            (let ((n-acc (+ i 1)))
                              (set! pos (+ saved-pos n-acc))
                              (values n-acc 0))))))))
                ;; verify-tree-fn (exact mirror of EMMU-KV tree commit + ASCENT mask check!)
                (lambda (toks-s32 pars-s32 _masks-u64 n _akb _temp _seed out-s32)
                  (let ((saved-pos pos))
                    (let walk ((cur 0) (depth 0))
                      (let ((pred (oracle (+ saved-pos depth))))
                        (s32vector-set! out-s32 depth pred)
                        (let ((child
                                (let scan ((c (+ cur 1)))
                                  (cond
                                   ((>= c n) #f)
                                   ((and (= (s32vector-ref pars-s32 c) cur)
                                         (= (s32vector-ref toks-s32 c) pred))
                                    c)
                                   (else (scan (+ c 1)))))))
                          (if (and child (< (+ depth 1) n))
                            (walk child (+ depth 1))
                            (let ((n-acc (+ depth 1)))
                              (set! pos (+ saved-pos n-acc))
                              (values n-acc 0))))))))
                ;; set-causal-experts-fn (no-op on mock oracle)
                (lambda (_mask8 _active? _budget) (void))
                ;; mtp-draft-fn: proposes 4 tokens, first 2 exact, 3rd perturbed -> tests partial rollback!
                (lambda (_cur max-n)
                  (let ((k (min 4 max-n)))
                    (let lp ((i 0) (acc '()))
                      (if (>= i k) (reverse acc)
                          (let ((v (if (< i 2) (oracle (+ pos i)) (+ 900 i))))
                            (lp (+ i 1) (cons v acc)))))))
                ;; self-draft-fn: proposes 3 tokens (first 1 exact, 2nd perturbed)
                (lambda (_cur max-n _topk _eos)
                  (let ((k (min 3 max-n)))
                    (let lp ((i 0) (acc '()))
                      (if (>= i k) (reverse acc)
                          (let ((v (if (< i 1) (oracle (+ pos i)) (+ 800 i))))
                            (lp (+ i 1) (cons v acc)))))))
                (lambda () pos)
                (lambda () 256)
                '(2))
               (lambda () pos))))))
    (let-values (((bk-ref pos-ref) (make-mock-bk))
                 ((bk-tst pos-tst) (make-mock-bk)))
      (let* ((ref-toks '())
             (tst-toks '())
             (eng-ref (make-decode-engine "b1-baseline" bk-ref))
             (eng-tst (make-decode-engine strategy-name bk-tst))
             (_ref    (decode-engine-run! eng-ref 50 prompt max-tokens 0.0 42
                                          (lambda (tk) (set! ref-toks (cons tk ref-toks)))))
             (tel-tst (decode-engine-run! eng-tst 50 prompt max-tokens 0.0 42
                                          (lambda (tk) (set! tst-toks (cons tk tst-toks))))))
        (unless (equal? (reverse ref-toks) (reverse tst-toks))
          (error "run-decode-lossless-parity-check: 0-ULP parity mismatch!"
                 strategy-name (reverse ref-toks) (reverse tst-toks)))
        (unless (= (pos-ref) (pos-tst))
          (error "run-decode-lossless-parity-check: KV/state pos mismatch after rollback!"
                 strategy-name (pos-ref) (pos-tst)))
        tel-tst))))
