;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases across 5
;;; properties) for Bounded Kontinuum Program IR, Atomic 6-Tuple Branch
;;; Rollback Coherence, Budget Conservation, COW Prefix Sharing & Built-In
;;; Verifier Determinism (`compiler/program-ir/core.ss`).

(import :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/compiler/program-ir/core)

(export program-ir-pbt-test)

(def (%tuple-spec n)
  (pbt.make-specification
    (lambda (v) (and (list? v) (= (length v) n)))
    (lambda (v) (car v))))

(def program-ir-pbt-test
  (test-suite "PBT: Bounded Kontinuum Program IR, Rollback Coherence, Budget & COW Conservation"

    ;; Property 1 (40 cases): Fail-closed validator admits valid bounded specs and
    ;; ALWAYS rejects arbitrary eval/shell keys or out-of-cap budgets.
    (test-case "PBT (40 cases): fail-closed Program IR budget & no-eval validator soundness"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 4096)    ;; max-tokens
                      (gen.generator-integer-range 1 16)      ;; max-branches
                      (gen.generator-integer-range 0 8)       ;; max-rewinds
                      (gen.generator-integer-range 50 300000) ;; max-wall-ms
                      (gen.generator-integer-range 0 2)       ;; strategy index
                      (gen.generator-integer-range 0 2))))    ;; injection key index
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((mt (list-ref tc 0))
                         (mb (list-ref tc 1))
                         (mr (list-ref tc 2))
                         (mw (list-ref tc 3))
                         (strat (list-ref '("race_verified" "rlvr_group" "verify_and_rewind") (list-ref tc 4)))
                         (inj-key (list-ref '("eval" "scheme" "lambda") (list-ref tc 5)))
                         (valid-obj
                          (hash ("strategy" strat)
                                ("branches" mb)
                                ("budget" (hash ("max_tokens" mt) ("max_branches" mb)
                                                ("max_rewinds" mr) ("max_wall_ms" mw)))
                                ("verifier" (hash ("kind" "json_object")))))
                         (inj-obj
                          (let ((h (hash ("strategy" strat)
                                         ("budget" (hash ("max_tokens" mt) ("max_branches" mb)
                                                         ("max_rewinds" mr) ("max_wall_ms" mw))))))
                            (hash-put! h inj-key "(+ 1 2)")
                            h))
                         (over-tok-obj
                          (hash ("strategy" strat)
                                ("budget" (hash ("max_tokens" (+ +program-ir-max-tokens-cap+ mt))
                                                ("max_branches" mb) ("max_rewinds" mr) ("max_wall_ms" mw)))))
                         (over-br-obj
                          (hash ("strategy" strat)
                                ("branches" (+ mb 1))
                                ("budget" (hash ("max_tokens" mt) ("max_branches" mb)
                                                ("max_rewinds" mr) ("max_wall_ms" mw))))))
                    (and (not (validate-inference-program-obj valid-obj))
                         (string? (validate-inference-program-obj inj-obj))
                         (string? (validate-inference-program-obj over-tok-obj))
                         (string? (validate-inference-program-obj over-br-obj))
                         (program-spec? (parse-inference-program-spec valid-obj)))))
                (%tuple-spec 6) name: 'program-ir-fail-closed-validator cases: 40 seed: 20261211)))
        (require-passed rep)))

    ;; Property 2 (40 cases): Atomic 6-tuple branch rollback coherence (Lean Thm 1).
    (test-case "PBT (40 cases): atomic 6-tuple rollback coherence & monotonic external effects"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 2048)   ;; ckpt-pos
                      (gen.generator-integer-range 0 64)     ;; ckpt-dfa
                      (gen.generator-integer-range 0 512)    ;; ckpt-rng
                      (gen.generator-integer-range 0 100)    ;; committed-delta (<= ckpt-pos)
                      (gen.generator-integer-range 0 16)     ;; ext-effects
                      (gen.generator-integer-range 1 16))))  ;; skew > 0
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((cpos (list-ref tc 0))
                         (cdfa (list-ref tc 1))
                         (crng (list-ref tc 2))
                         (ccom (min cpos (list-ref tc 3)))
                         (ext  (list-ref tc 4))
                         (skew (list-ref tc 5)))
                    (and (program-branch-rollback-coherent?
                           cpos cpos cdfa crng cpos cdfa crng ccom ext ext)
                         ;; Skewing SSM pos breaks coherence
                         (not (program-branch-rollback-coherent?
                                cpos (+ cpos skew) cdfa crng cpos cdfa crng ccom ext ext))
                         ;; Skewing DFA state breaks coherence
                         (not (program-branch-rollback-coherent?
                                cpos cpos (+ cdfa skew) crng cpos cdfa crng ccom ext ext))
                         ;; Rewinding before committed output breaks coherence
                         (not (program-branch-rollback-coherent?
                                cpos cpos cdfa crng cpos cdfa crng (+ cpos skew) ext ext))
                         ;; Replaying external effects breaks coherence
                         (not (program-branch-rollback-coherent?
                                cpos cpos cdfa crng cpos cdfa crng ccom ext (+ ext skew))))))
                (%tuple-spec 6) name: 'program-ir-atomic-6tuple-coherence cases: 40 seed: 20261212)))
        (require-passed rep)))

    ;; Property 3 (40 cases): Bounded termination & hard budget gate (Lean Thm 2).
    (test-case "PBT (40 cases): bounded budget step admission fails closed at exact boundary"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 2048)    ;; max-tokens
                      (gen.generator-integer-range 0 8)       ;; max-rewinds
                      (gen.generator-integer-range 100 60000) ;; max-wall-ms
                      (gen.generator-integer-range 0 2047)    ;; raw-toks
                      (gen.generator-integer-range 0 8))))    ;; raw-rew
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((mt (list-ref tc 0))
                         (mr (list-ref tc 1))
                         (mw (list-ref tc 2))
                         (ut (modulo (list-ref tc 3) mt))
                         (ur (if (= mr 0) 0 (modulo (list-ref tc 4) (+ mr 1))))
                         (bud (make-program-budget mt 4 mr mw)))
                    (and (program-budget-admit-step? bud ut ur 0.0)
                         (not (program-budget-admit-step? bud mt ur 0.0))
                         (not (program-budget-admit-step? bud ut (+ mr 1) 0.0))
                         (not (program-budget-admit-step? bud ut ur (exact->inexact mw))))))
                (%tuple-spec 5) name: 'program-ir-budget-termination-gate cases: 40 seed: 20261213)))
        (require-passed rep)))

    ;; Property 4 (40 cases): COW prefix block conservation (Lean Thm 6: saved + P == G * P).
    (test-case "PBT (40 cases): COW prefix block conservation satisfies saved + P = G * P"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 16)      ;; group-size G
                      (gen.generator-integer-range 1 256))))  ;; prefix-blocks P
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((g (car tc))
                         (p (cadr tc))
                         (saved (program-cow-prefix-blocks-saved g p)))
                    (and (>= saved 0)
                         (= (+ saved p) (* g p)))))
                (%tuple-spec 2) name: 'program-ir-cow-prefix-conservation cases: 40 seed: 20261214)))
        (require-passed rep)))

    ;; Property 5 (40 cases): Fenced code extraction & built-in verifier determinism.
    (test-case "PBT (40 cases): fenced-code extraction and built-in verifier determinism"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 1 9999)    ;; val
                      (gen.generator-integer-range 0 1)       ;; include-forbid?
                      (gen.generator-integer-range 0 2))))    ;; fence style
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((val (number->string (list-ref tc 0)))
                         (bad? (= (list-ref tc 1) 1))
                         (lang (list-ref '("sql" "python" "") (list-ref tc 2)))
                         (code (string-append "SELECT " val ";"))
                         (fenced (string-append "Here is the query:\n```" lang "\n" code "\n```\nDone."))
                         (json-txt (string-append
                                     "prefix {\"ans\":" val
                                     (if bad? ",\"note\":\"DROP_IT\"" ",\"note\":\"safe\"")
                                     "} suffix"))
                         (vspec (parse-verifier-spec
                                  (hash ("kind" "json_schema_keys")
                                        ("required_keys" '("ans" "note"))
                                        ("forbid_substrings" '("DROP_IT"))))))
                    (let-values (((ok1 r1 d1 h1) (verify-candidate-builtin vspec json-txt))
                                 ((ok2 r2 d2 h2) (verify-candidate-builtin vspec json-txt)))
                      (and (string=? (extract-fenced-code-block fenced) code)
                           (eq? ok1 ok2)
                           (= r1 r2)
                           (string=? d1 d2)
                           (equal? h1 h2)
                           (eq? ok1 (not bad?))
                           (if bad? (equal? h1 "DROP_IT") (not h1))))))
                (%tuple-spec 3) name: 'program-ir-verifier-determinism cases: 40 seed: 20261215)))
        (require-passed rep)))

    ;; Property 6 (40 cases): `speculative_w` & `use_lineage_pool` fail-closed validation on
    ;; both `inference_program` and `rlvr_rollout`.
    (test-case "PBT (40 cases): speculative_w bounds and lineage-pool defaults"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range -4 14)     ;; speculative_w (valid: 0..8)
                      (gen.generator-integer-range 0 1))))    ;; explicit use_lineage_pool?
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((sw (car tc))
                         (explicit-lp? (= (cadr tc) 1))
                         (valid? (and (>= sw 0) (<= sw +program-ir-max-spec-w-cap+)))
                         (rl (if explicit-lp?
                               (hash ("group_size" 4) ("max_tokens" 16) ("speculative_w" sw) ("use_lineage_pool" #f))
                               (hash ("group_size" 4) ("max_tokens" 16) ("speculative_w" sw))))
                         (pg (hash ("strategy" "fork_on_uncertainty")
                                   ("branches" 4)
                                   ("speculative_w" sw)
                                   ("budget" (hash ("max_tokens" 64) ("max_branches" 4)
                                                   ("max_rewinds" 1) ("max_wall_ms" 5000)))))
                         (err-rl (validate-rlvr-rollout-obj rl))
                         (err-pg (validate-inference-program-obj pg)))
                    (if valid?
                      (let ((sr (parse-rlvr-rollout->program-spec rl))
                            (sp (parse-inference-program-spec pg)))
                        (and (not err-rl) (not err-pg)
                             (= (program-spec-speculative-w sr) sw)
                             (eq? (program-spec-use-lineage-pool? sr) (and (not explicit-lp?) (> sw 0)))
                             (= (program-spec-speculative-w sp) sw)
                             (= (program-spec-fork-margin-threshold sp) 2.0)))
                      (and (string? err-rl) (string? err-pg)))))
                (%tuple-spec 2) name: 'program-ir-spec-w-bounds cases: 40 seed: 20261216)))
        (require-passed rep)))

    ;; Property 7 (40 cases): In-flight margin-triggered uncertainty fork admission &
    ;; trunk token conservation law `(K - 1) * trunk_steps + trunk_steps == K * trunk_steps`.
    (test-case "PBT (40 cases): uncertainty fork admission and trunk token conservation"
      (let* ((gen-tc
              (gen.generator-sequence
                (list (gen.generator-integer-range 0 1)       ;; already-forked?
                      (gen.generator-integer-range 1 16)      ;; target-k
                      (gen.generator-integer-range 0 8)       ;; top-count
                      (gen.generator-integer-range 0 100)     ;; margin * 10
                      (gen.generator-integer-range 0 100)     ;; thresh * 10
                      (gen.generator-integer-range 0 64))))   ;; trunk-steps
             (rep
              (pbt.check-property gen-tc
                (lambda (tc)
                  (let* ((af? (= (list-ref tc 0) 1))
                         (k   (list-ref tc 1))
                         (tc2 (list-ref tc 2))
                         (mg  (/ (exact->inexact (list-ref tc 3)) 10.0))
                         (th  (/ (exact->inexact (list-ref tc 4)) 10.0))
                         (ts  (list-ref tc 5))
                         (adm (program-uncertainty-fork-admit? af? k tc2 mg th))
                         (saved (program-trunk-tokens-saved k ts))
                         (expected (and (not af?) (> k 1) (>= tc2 2) (> th 0.0) (< mg th))))
                    (and (eq? adm expected)
                         (>= saved 0)
                         (= (+ saved ts) (* k ts)))))
                (%tuple-spec 6) name: 'program-ir-uncertainty-fork-law cases: 40 seed: 20261217)))
        (require-passed rep)))))
