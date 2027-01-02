;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Single-Source Bounded Kontinuum Program IR & 0-ULP RLVR Rollout Core
;;; (`compiler/program-ir/core.ss`):
;;;   Defines, validates (fail-closed), and parses the bounded, non-Turing-complete
;;;   Kontinuum Program IR for Route 1's Continuation-Native Inference-Time Compute
;;;   VM and 0-ULP RLVR/GRPO multi-turn group rollouts:
;;;     - Hard budgets (`max_tokens`, `max_branches`, `max_rewinds`, `max_wall_ms`)
;;;     - Zero arbitrary `eval` / unbounded recursion
;;;     - Typed built-in and opt-in external verifier specifications
;;;     - Pure rollback-coherence & COW prefix-conservation algebra matching
;;;       `Kontinuum.Architecture.ComposableContinuationProgramAndPlanIr`
;;;   Imports ONLY `:std/encoding/json` (zero FFI, zero `:std/net`,
;;;   strictly zero untyped wildcards).

(import :std/encoding/json
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim) :std/sync/atomic)

(export +program-ir-max-tokens-cap+
        +program-ir-max-branches-cap+
        +program-ir-max-rewinds-cap+
        +program-ir-max-wall-ms-cap+
        +program-ir-max-turns-cap+
        +program-ir-max-spec-w-cap+
        (struct-out program-budget)
        (struct-out verifier-spec)
        (struct-out program-spec)
        validate-verifier-obj
        validate-inference-program-obj
        validate-rlvr-rollout-obj
        parse-verifier-spec
        parse-inference-program-spec
        parse-rlvr-rollout->program-spec
        program-budget-admit-step?
        program-budget-params-valid?
        branch-rollback-valid?
        rollout-receipt-valid?
        program-cow-prefix-blocks-saved
        program-branch-rollback-coherent?
        program-uncertainty-fork-admit?
        program-trunk-tokens-saved
        extract-fenced-code-block
        verify-candidate-builtin program-ir-core-fault-count reset-program-ir-core-fault-count!)
(def *program-ir-core-fault-count* (make-atomic-fxbox 0)) (def (program-ir-core-fault-count) => :fixnum (atomic-fxbox-ref *program-ir-core-fault-count* (memory-order acquire))) (def (reset-program-ir-core-fault-count!) => :void (atomic-fxbox-set! *program-ir-core-fault-count* 0 (memory-order release)) (void)) (def (%program-ir-core-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *program-ir-core-fault-count* 1 (memory-order relaxed)) #f)

(def +program-ir-max-tokens-cap+   4096)
(def +program-ir-max-branches-cap+ 16)
(def +program-ir-max-rewinds-cap+  8)
(def +program-ir-max-wall-ms-cap+  300000)
(def +program-ir-max-turns-cap+    4)
(def +program-ir-max-spec-w-cap+   8)

(def +valid-program-strategies+
  '("race_verified" "rlvr_group" "verify_and_rewind" "fork_on_uncertainty"))

(def +valid-verifier-kinds+
  '("none" "json_object" "json_schema_keys" "contains_all" "forbid_substrings"
    "regex_match" "sql_readonly" "python_unittest"))

(def %pir-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%hget obj (key : :string))
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-ref obj key)))
      (if (void? v) #f v))
    #f))

(def (%exact-int-range? v (lo : :fixnum) (hi : :fixnum))
  => :boolean
  (and (integer? v) (exact? v) (>= v lo) (<= v hi)))

(def (%finite-real-range? v (lo : :flonum) (hi : :flonum) (strict-lo? : :boolean := #f))
  => :boolean
  (and (real? v)
       (finite? v)
       (if strict-lo? (> v lo) (>= v lo))
       (<= v hi)))

(def (%opt-bool? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (boolean? (hash-ref obj key))
    #t))

(def (%opt-nonempty-str? obj (key : :string))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-ref obj key)))
      (and (string? v) (fx> (string-length v) 0)))
    #t))

(def (%str-list? xs (max-len : :fixnum))
  => :boolean
  (and (list? xs)
       (fx<= (length xs) max-len)
       (let lp ((rs xs))
         => :boolean
         (cond
          ((null? rs) #t)
          ((and (string? (car rs)) (fx> (string-length (car rs)) 0)) (lp (cdr rs)))
          (else #f)))))

(def (%opt-str-list? obj (key : :string) (max-len : :fixnum))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (%str-list? (hash-ref obj key) max-len)
    #t))

(def (%char-lower (c : :char))
  => :char
  (let ((n (char->integer c)))
    (if (and (fx>= n 65) (fx<= n 90))
      (integer->char (fx+ n 32))
      c)))

(def (%str-contains? (hay : :string) (needle : :string) (ci? : :boolean := #f))
  => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((fx= nlen 0) #t)
     ((fx> nlen hlen) #f)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          => :boolean
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              => :boolean
              (cond
               ((fx= j nlen) #t)
               ((if ci?
                  (char=? (%char-lower (string-ref hay (fx+ i j)))
                          (%char-lower (string-ref needle j)))
                  (char=? (string-ref hay (fx+ i j)) (string-ref needle j)))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (%str-find-from (hay : :string) (needle : :string) (start : :fixnum))
  => :fixnum
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((fx= nlen 0) start)
     ((fx> (fx+ start nlen) hlen) -1)
     (else
      (let ((lim (fx- hlen nlen)))
        (let outer ((i start :- :fixnum))
          => :fixnum
          (if (fx> i lim)
            -1
            (let inner ((j 0 :- :fixnum))
              => :fixnum
              (cond
               ((fx= j nlen) i)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1))))))))))))

(def (%str-trim (s : :string)) => :string (str-trim s))

;; ============================================================================
;; 1. Typed Program IR & Verifier Structs
;; ============================================================================

(defstruct program-budget
  ((max-tokens   : :fixnum)
   (max-branches : :fixnum)
   (max-rewinds  : :fixnum)
   (max-wall-ms  : :fixnum))
  final: #t)

(defstruct verifier-spec
  ((kind                :  :string)   ;; one of +valid-verifier-kinds+
   (required-keys       :  :list)     ;; for json_schema_keys
   (contains-all        :  :list)     ;; substrings required
   (forbid-substrings   :  :list)     ;; substrings forbidden
   (regex-pattern       :? :string)   ;; for regex_match
   (sql-setup           :? :string)   ;; for sql_readonly
   (sql-assert-query    :? :string)   ;; for sql_readonly
   (sql-expect-substr   :? :string)   ;; for sql_readonly
   (python-test-harness :? :string)   ;; for python_unittest
   (timeout-ms          :  :fixnum))  ;; per-verification timeout
  final: #t)

(defstruct program-spec
  ((strategy              :  :string) ;; "race_verified" | "rlvr_group" | "verify_and_rewind" | "fork_on_uncertainty"
   (budget                :  program-budget)
   (branches              :  :fixnum)
   (max-branch-tokens     :  :fixnum) ;; 0 = derive from budget
   (base-seed             :  :integer)
   (temperature           :  :flonum)
   (top-p                 :  :flonum)
   (clause-delimiters     :  :list)
   (margin-threshold      :  :flonum)
   (loop-target-passes    :  :fixnum)
   (verifier              :  verifier-spec)
   (branch-initial-bans   :  :list)   ;; optional list of per-branch ban strings
   (linear-effect-id      :? :string)
   (turns                 :  :fixnum)
   (turn-feedback-prefix  :  :string)
   (return-token-ids?     :  :boolean)
   (return-logprobs?      :  :boolean)
   (verify-0ulp?          :  :boolean)
   (dfa-regex             :? :string)
   (speculative-w         :  :fixnum) ;; 0..8 in-VM 0-ULP speculative draft window
   (use-lineage-pool?     :  :boolean)
   (fork-margin-threshold :  :flonum)) ;; > 0.0 enables in-flight top-2 margin SRFI-226 fork
  final: #t)

;; ============================================================================
;; 2. Fail-Closed Program IR & RLVR Validators (Zero Eval, Hard Budgets)
;; ============================================================================

(def (validate-verifier-obj v)
  (cond
   ((not (hash-table? v))
    "invalid verifier: expected JSON object")
   ((let ((k (%hget v "kind")))
      (not (and (string? k) (member k +valid-verifier-kinds+))))
    "invalid verifier.kind: unsupported verifier kind")
   ((or (hash-key? v "eval") (hash-key? v "shell_cmd") (hash-key? v "command"))
    "invalid verifier: arbitrary eval or raw shell commands are forbidden")
   ((not (%opt-str-list? v "required_keys" 32))
    "invalid verifier.required_keys: expected list of up to 32 non-empty strings")
   ((not (%opt-str-list? v "contains_all" 32))
    "invalid verifier.contains_all: expected list of up to 32 non-empty strings")
   ((not (%opt-str-list? v "forbid_substrings" 32))
    "invalid verifier.forbid_substrings: expected list of up to 32 non-empty strings")
   ((not (%opt-nonempty-str? v "regex_pattern"))
    "invalid verifier.regex_pattern: expected non-empty string")
   ((not (%opt-nonempty-str? v "sql_setup"))
    "invalid verifier.sql_setup: expected non-empty string")
   ((not (%opt-nonempty-str? v "sql_assert_query"))
    "invalid verifier.sql_assert_query: expected non-empty string")
   ((not (%opt-nonempty-str? v "sql_expect_substr"))
    "invalid verifier.sql_expect_substr: expected non-empty string")
   ((not (%opt-nonempty-str? v "python_test_harness"))
    "invalid verifier.python_test_harness: expected non-empty string")
   ((and (hash-key? v "timeout_ms")
         (not (%exact-int-range? (hash-ref v "timeout_ms") 50 30000)))
    "invalid verifier.timeout_ms: expected exact integer in [50, 30000]")
   ((and (equal? (%hget v "kind") "regex_match")
         (not (and (string? (%hget v "regex_pattern"))
                   (fx> (string-length (%hget v "regex_pattern")) 0))))
    "invalid verifier: regex_match requires non-empty regex_pattern")
   ((and (equal? (%hget v "kind") "sql_readonly")
         (not (and (string? (%hget v "sql_assert_query"))
                   (fx> (string-length (%hget v "sql_assert_query")) 0))))
    "invalid verifier: sql_readonly requires non-empty sql_assert_query")
   ((and (equal? (%hget v "kind") "python_unittest")
         (not (and (string? (%hget v "python_test_harness"))
                   (fx> (string-length (%hget v "python_test_harness")) 0))))
    "invalid verifier: python_unittest requires non-empty python_test_harness")
   (else #f)))

(def (%validate-budget-obj b)
  (cond
   ((not (hash-table? b))
    "invalid inference_program.budget: expected JSON object with max_tokens, max_branches, max_rewinds, max_wall_ms")
   ((not (%exact-int-range? (%hget b "max_tokens") 1 +program-ir-max-tokens-cap+))
    "invalid budget.max_tokens: expected exact integer in [1, 4096]")
   ((not (%exact-int-range? (%hget b "max_branches") 1 +program-ir-max-branches-cap+))
    "invalid budget.max_branches: expected exact integer in [1, 16]")
   ((not (%exact-int-range? (%hget b "max_rewinds") 0 +program-ir-max-rewinds-cap+))
    "invalid budget.max_rewinds: expected exact integer in [0, 8]")
   ((not (%exact-int-range? (%hget b "max_wall_ms") 50 +program-ir-max-wall-ms-cap+))
    "invalid budget.max_wall_ms: expected exact integer in [50, 300000]")
   (else #f)))

(def (validate-inference-program-obj prog)
  (cond
   ((not (hash-table? prog))
    "invalid inference_program: expected JSON object")
   ((or (hash-key? prog "eval") (hash-key? prog "scheme") (hash-key? prog "lambda"))
    "invalid inference_program: arbitrary code evaluation is forbidden; use bounded Program IR")
   ((let ((s (%hget prog "strategy")))
      (not (and (string? s) (member s +valid-program-strategies+))))
    "invalid inference_program.strategy: expected race_verified, rlvr_group, verify_and_rewind, or fork_on_uncertainty")
   ((%validate-budget-obj (%hget prog "budget"))
    => (lambda (err) err))
   ((and (hash-key? prog "branches")
         (let ((br (hash-ref prog "branches"))
               (mb (%hget (%hget prog "budget") "max_branches")))
           (not (%exact-int-range? br 1 (if (fixnum? mb) mb +program-ir-max-branches-cap+)))))
    "invalid inference_program.branches: must be exact integer in [1, budget.max_branches]")
   ((and (hash-key? prog "max_branch_tokens")
         (let ((mbt (hash-ref prog "max_branch_tokens"))
               (mt (%hget (%hget prog "budget") "max_tokens")))
           (not (%exact-int-range? mbt 1 (if (fixnum? mt) mt +program-ir-max-tokens-cap+)))))
    "invalid inference_program.max_branch_tokens: must be exact integer in [1, budget.max_tokens]")
   ((and (hash-key? prog "temperature")
         (not (%finite-real-range? (hash-ref prog "temperature") 0.0 2.0 #f)))
    "invalid inference_program.temperature: expected real in [0.0, 2.0]")
   ((and (hash-key? prog "top_p")
         (not (%finite-real-range? (hash-ref prog "top_p") 0.0 1.0 #t)))
    "invalid inference_program.top_p: expected real in (0.0, 1.0]")
   ((and (hash-key? prog "base_seed")
         (let ((sd (hash-ref prog "base_seed")))
           (not (and (integer? sd) (exact? sd)))))
    "invalid inference_program.base_seed: expected exact integer")
   ((and (hash-key? prog "turns")
         (not (%exact-int-range? (hash-ref prog "turns") 1 +program-ir-max-turns-cap+)))
    "invalid inference_program.turns: expected exact integer in [1, 4]")
   ((and (hash-key? prog "loop_target_passes")
         (not (%exact-int-range? (hash-ref prog "loop_target_passes") 1 4)))
    "invalid inference_program.loop_target_passes: expected exact integer in [1, 4]")
   ((and (hash-key? prog "margin_threshold")
         (not (%finite-real-range? (hash-ref prog "margin_threshold") 0.0 50.0 #f)))
    "invalid inference_program.margin_threshold: expected real in [0.0, 50.0]")
   ((not (%opt-str-list? prog "clause_delimiters" 8))
    "invalid inference_program.clause_delimiters: expected list of up to 8 non-empty strings")
   ((not (%opt-str-list? prog "branch_initial_bans" 16))
    "invalid inference_program.branch_initial_bans: expected list of up to 16 non-empty strings")
   ((not (%opt-nonempty-str? prog "linear_effect_id"))
    "invalid inference_program.linear_effect_id: expected non-empty string")
   ((not (%opt-nonempty-str? prog "dfa_regex"))
    "invalid inference_program.dfa_regex: expected non-empty string")
   ((not (%opt-bool? prog "return_token_ids"))
    "invalid inference_program.return_token_ids: expected boolean")
   ((not (%opt-bool? prog "return_logprobs"))
    "invalid inference_program.return_logprobs: expected boolean")
   ((not (%opt-bool? prog "verify_0ulp"))
    "invalid inference_program.verify_0ulp: expected boolean")
   ((and (hash-key? prog "speculative_w")
         (not (%exact-int-range? (hash-ref prog "speculative_w") 0 +program-ir-max-spec-w-cap+)))
    "invalid inference_program.speculative_w: expected exact integer in [0, 8]")
   ((not (%opt-bool? prog "use_lineage_pool"))
    "invalid inference_program.use_lineage_pool: expected boolean")
   ((and (hash-key? prog "fork_margin_threshold")
         (not (%finite-real-range? (hash-ref prog "fork_margin_threshold") 0.0 50.0 #f)))
    "invalid inference_program.fork_margin_threshold: expected real in [0.0, 50.0]")
   ((and (hash-key? prog "verifier")
         (validate-verifier-obj (hash-ref prog "verifier")))
    => (lambda (err) err))
   (else #f)))

(def (validate-rlvr-rollout-obj rl)
  (cond
   ((not (hash-table? rl))
    "invalid rlvr_rollout: expected JSON object")
   ((or (hash-key? rl "eval") (hash-key? rl "scheme") (hash-key? rl "lambda"))
    "invalid rlvr_rollout: arbitrary code evaluation is forbidden; use bounded Program IR")
   ((and (hash-key? rl "group_size")
         (not (%exact-int-range? (hash-ref rl "group_size") 1 +program-ir-max-branches-cap+)))
    "invalid rlvr_rollout.group_size: expected exact integer in [1, 16]")
   ((and (hash-key? rl "base_seed")
         (let ((sd (hash-ref rl "base_seed")))
           (not (and (integer? sd) (exact? sd)))))
    "invalid rlvr_rollout.base_seed: expected exact integer")
   ((and (hash-key? rl "turns")
         (not (%exact-int-range? (hash-ref rl "turns") 1 +program-ir-max-turns-cap+)))
    "invalid rlvr_rollout.turns: expected exact integer in [1, 4]")
   ((and (hash-key? rl "max_tokens")
         (not (%exact-int-range? (hash-ref rl "max_tokens") 1 +program-ir-max-tokens-cap+)))
    "invalid rlvr_rollout.max_tokens: expected exact integer in [1, 4096]")
   ((and (hash-key? rl "max_wall_ms")
         (not (%exact-int-range? (hash-ref rl "max_wall_ms") 50 +program-ir-max-wall-ms-cap+)))
    "invalid rlvr_rollout.max_wall_ms: expected exact integer in [50, 300000]")
   ((and (hash-key? rl "temperature")
         (not (%finite-real-range? (hash-ref rl "temperature") 0.0 2.0 #f)))
    "invalid rlvr_rollout.temperature: expected real in [0.0, 2.0]")
   ((and (hash-key? rl "top_p")
         (not (%finite-real-range? (hash-ref rl "top_p") 0.0 1.0 #t)))
    "invalid rlvr_rollout.top_p: expected real in (0.0, 1.0]")
   ((not (%opt-bool? rl "return_token_ids"))
    "invalid rlvr_rollout.return_token_ids: expected boolean")
   ((not (%opt-bool? rl "return_logprobs"))
    "invalid rlvr_rollout.return_logprobs: expected boolean")
   ((not (%opt-bool? rl "verify_0ulp"))
    "invalid rlvr_rollout.verify_0ulp: expected boolean")
   ((and (hash-key? rl "speculative_w")
         (not (%exact-int-range? (hash-ref rl "speculative_w") 0 +program-ir-max-spec-w-cap+)))
    "invalid rlvr_rollout.speculative_w: expected exact integer in [0, 8]")
   ((not (%opt-bool? rl "use_lineage_pool"))
    "invalid rlvr_rollout.use_lineage_pool: expected boolean")
   ((and (hash-key? rl "verifier")
         (validate-verifier-obj (hash-ref rl "verifier")))
    => (lambda (err) err))
   (else #f)))

;; ============================================================================
;; 3. Parsers (Normalized to Canonical `program-spec`)
;; ============================================================================

(def (parse-verifier-spec v)
  => verifier-spec
  (if (not v)
    (make-verifier-spec "none" '() '() '() #f #f #f #f #f 2000)
    (begin
      (unless (hash-table? v)
        (error "parse-verifier-spec: expected JSON object or #f" v))
      (let ((err (validate-verifier-obj v)))
        (when err (error "parse-verifier-spec: validation failed" err)))
      (make-verifier-spec
        (or (%hget v "kind") "none")
        (or (%hget v "required_keys") '())
        (or (%hget v "contains_all") '())
        (or (%hget v "forbid_substrings") '())
        (%hget v "regex_pattern")
        (%hget v "sql_setup")
        (%hget v "sql_assert_query")
        (%hget v "sql_expect_substr")
        (%hget v "python_test_harness")
        (let ((tm (%hget v "timeout_ms"))) (if (fixnum? tm) tm 2000))))))

(def (parse-inference-program-spec prog
                                   (req-temp : :flonum := 0.0)
                                   (req-top-p : :flonum := 1.0)
                                   (req-seed : :integer := 0))
  => program-spec
  (let ((err (validate-inference-program-obj prog)))
    (when err (error "parse-inference-program-spec: validation failed" err)))
  (let* ((b (%hget prog "budget"))
         (max-t (:- (%hget b "max_tokens") :fixnum))
         (max-b (:- (%hget b "max_branches") :fixnum))
         (max-r (:- (%hget b "max_rewinds") :fixnum))
         (max-w (:- (%hget b "max_wall_ms") :fixnum))
         (bud (make-program-budget max-t max-b max-r max-w))
         (strat (:- (%hget prog "strategy") :string))
         (br-raw (%hget prog "branches"))
         (br (if (fixnum? br-raw) (fxmin max-b (fxmax 1 br-raw)) max-b))
         (mbt-raw (%hget prog "max_branch_tokens"))
         (mbt (if (fixnum? mbt-raw) (fxmin max-t (fxmax 1 mbt-raw)) 0))
         (sd-raw (%hget prog "base_seed"))
         (sd (bitwise-and (if (and (integer? sd-raw) (exact? sd-raw)) sd-raw req-seed)
                          #xffffffffffffffff))
         (t-raw (%hget prog "temperature"))
         (temp (if (real? t-raw) (exact->inexact t-raw) req-temp))
         (tp-raw (%hget prog "top_p"))
         (top-p (if (real? tp-raw) (exact->inexact tp-raw) req-top-p))
         (delims (or (%hget prog "clause_delimiters") '()))
         (m-raw (%hget prog "margin_threshold"))
         (margin (if (real? m-raw) (exact->inexact m-raw) 0.0))
         (lp-raw (%hget prog "loop_target_passes"))
         (loop-p (if (fixnum? lp-raw) lp-raw 1))
         (vspec (parse-verifier-spec (%hget prog "verifier")))
         (bans (or (%hget prog "branch_initial_bans") '()))
         (le-id (%hget prog "linear_effect_id"))
         (turns-raw (%hget prog "turns"))
         (turns (if (fixnum? turns-raw) turns-raw 1))
         (fb-pref (or (%hget prog "turn_feedback_prefix") "\nVerifier feedback: "))
         (ret-ids? (if (hash-key? prog "return_token_ids")
                     (eq? (hash-ref prog "return_token_ids") #t)
                     (string=? strat "rlvr_group")))
         (ret-lps? (if (hash-key? prog "return_logprobs")
                     (eq? (hash-ref prog "return_logprobs") #t)
                     (string=? strat "rlvr_group")))
         (v0ulp? (if (hash-key? prog "verify_0ulp")
                   (eq? (hash-ref prog "verify_0ulp") #t)
                   #t))
         (dfa-rx (%hget prog "dfa_regex"))
         (sw-raw (%hget prog "speculative_w"))
         (spec-w (if (fixnum? sw-raw) (fxmax 0 (fxmin +program-ir-max-spec-w-cap+ sw-raw)) 0))
         (use-lp? (if (hash-key? prog "use_lineage_pool")
                    (eq? (hash-ref prog "use_lineage_pool") #t)
                    (fx> spec-w 0)))
         (fm-raw (%hget prog "fork_margin_threshold"))
         (fork-m (cond
                  ((real? fm-raw) (exact->inexact fm-raw))
                  ((string=? strat "fork_on_uncertainty") 2.0)
                  (else 0.0))))
    (make-program-spec strat bud br mbt sd temp top-p delims margin loop-p vspec
                       bans le-id turns fb-pref ret-ids? ret-lps? v0ulp? dfa-rx
                       spec-w use-lp? fork-m)))

(def (parse-rlvr-rollout->program-spec rl
                                       (req-max-toks : :fixnum := 32)
                                       (req-n : :fixnum := 1)
                                       (req-temp : :flonum := 0.7)
                                       (req-top-p : :flonum := 1.0)
                                       (req-seed : :integer := 0))
  => program-spec
  (let ((err (validate-rlvr-rollout-obj rl)))
    (when err (error "parse-rlvr-rollout->program-spec: validation failed" err)))
  (let* ((g-raw (%hget rl "group_size"))
         (g (fxmax 1 (fxmin +program-ir-max-branches-cap+
                            (cond ((fixnum? g-raw) g-raw)
                                  ((fx> req-n 1) req-n)
                                  (else 4)))))
         (mt-raw (%hget rl "max_tokens"))
         (mt (if (fixnum? mt-raw) mt-raw (fxmax 1 (fxmin +program-ir-max-tokens-cap+ req-max-toks))))
         (mw-raw (%hget rl "max_wall_ms"))
         (mw (if (fixnum? mw-raw) mw-raw 60000))
         (turns-raw (%hget rl "turns"))
         (turns (if (fixnum? turns-raw) turns-raw 1))
         (sd-raw (%hget rl "base_seed"))
         (sd (bitwise-and (if (and (integer? sd-raw) (exact? sd-raw)) sd-raw req-seed)
                          #xffffffffffffffff))
         (t-raw (%hget rl "temperature"))
         (temp (if (real? t-raw) (exact->inexact t-raw) req-temp))
         (tp-raw (%hget rl "top_p"))
         (top-p (if (real? tp-raw) (exact->inexact tp-raw) req-top-p))
         (bud (make-program-budget (fxmin +program-ir-max-tokens-cap+ (fx* mt turns g)) g 0 mw))
         (vspec (parse-verifier-spec (%hget rl "verifier")))
         (ret-ids? (if (hash-key? rl "return_token_ids") (eq? (hash-ref rl "return_token_ids") #t) #t))
         (ret-lps? (if (hash-key? rl "return_logprobs") (eq? (hash-ref rl "return_logprobs") #t) #t))
         (v0ulp? (if (hash-key? rl "verify_0ulp") (eq? (hash-ref rl "verify_0ulp") #t) #t))
         (sw-raw (%hget rl "speculative_w"))
         (spec-w (if (fixnum? sw-raw) (fxmax 0 (fxmin +program-ir-max-spec-w-cap+ sw-raw)) 0))
         (use-lp? (if (hash-key? rl "use_lineage_pool")
                    (eq? (hash-ref rl "use_lineage_pool") #t)
                    (fx> spec-w 0))))
    (make-program-spec "rlvr_group" bud g mt sd temp top-p '() 0.0 1 vspec
                       '() #f turns "\nVerifier feedback: " ret-ids? ret-lps? v0ulp? #f
                       spec-w use-lp? 0.0)))

;; ============================================================================
;; 4. Pure Formal-Invariant Algebra (Mirrors Lean 4 Theorems 1, 2, 6)
;; ============================================================================

(def (program-budget-params-valid? (max-tokens : :fixnum)
                                   (max-branches : :fixnum)
                                   (max-rewinds : :fixnum)
                                   (max-wall-ms : :fixnum))
  => :boolean
  (and (fx>= max-tokens 1) (fx<= max-tokens 65536)
       (fx>= max-branches 1) (fx<= max-branches 64)
       (fx>= max-rewinds 0) (fx<= max-rewinds 256)
       (fx>= max-wall-ms 1) (fx<= max-wall-ms 600000)))

(def (branch-rollback-valid? (committed-out-pos : :fixnum)
                             (ckpt-pos : :fixnum)
                             (dfa-state : :fixnum)
                             (rng-step : :fixnum))
  => :boolean
  (and (fx>= committed-out-pos 0)
       (fx>= ckpt-pos committed-out-pos)
       (fx>= dfa-state 0)
       (fx>= rng-step 0)))

(def (rollout-receipt-valid? (group-size : :fixnum)
                             (prefix-blocks : :fixnum)
                             (saved-prefix-blocks : :fixnum)
                             (audit-0ulp : :fixnum)
                             (max-drift-ulp : :fixnum)
                             (live-slabs-after-drain : :fixnum))
  => :boolean
  (and (fx>= group-size 1) (fx<= group-size 64)
       (fx>= prefix-blocks 0)
       (fx>= max-drift-ulp 0)
       (fx= saved-prefix-blocks (fx* (fx- group-size 1) prefix-blocks))
       (or (fx= audit-0ulp 0)
           (and (fx= audit-0ulp 1) (fx= max-drift-ulp 0)))
       (fx= live-slabs-after-drain 0)))

(def (program-budget-admit-step? (bud : program-budget)
                                 (used-toks : :fixnum)
                                 (used-rewinds : :fixnum)
                                 (elapsed-ms : :flonum))
  => :boolean
  (using (b bud :- program-budget)
    (and (fx> b.max-tokens 0)
         (fx>= b.max-rewinds 0)
         (fx> b.max-wall-ms 0)
         (fx>= used-toks 0)
         (fx< used-toks b.max-tokens)
         (fx>= used-rewinds 0)
         (fx<= used-rewinds b.max-rewinds)
         (finite? elapsed-ms)
         (>= elapsed-ms 0.0)
         (< elapsed-ms (exact->inexact b.max-wall-ms)))))

(def (program-cow-prefix-blocks-saved (group-size : :fixnum) (prefix-blocks : :fixnum))
  => :fixnum
  (if (and (fx> group-size 1) (fx> prefix-blocks 0))
    (fx* (fx- group-size 1) prefix-blocks)
    0))

(def (program-uncertainty-fork-admit? (already-forked? : :boolean)
                                      (target-k : :fixnum)
                                      (top-count : :fixnum)
                                      (margin : :flonum)
                                      (fork-threshold : :flonum))
  => :boolean
  (and (not already-forked?)
       (fx> target-k 1)
       (fx>= top-count 2)
       (finite? margin)
       (>= margin 0.0)
       (finite? fork-threshold)
       (> fork-threshold 0.0)
       (< margin fork-threshold)))

(def (program-trunk-tokens-saved (fanout-k : :fixnum) (trunk-steps : :fixnum))
  => :fixnum
  (if (and (fx> fanout-k 1) (fx> trunk-steps 0))
    (fx* (fx- fanout-k 1) trunk-steps)
    0))

(def (program-branch-rollback-coherent? (kv-pos : :fixnum) (ssm-pos : :fixnum)
                                        (dfa-st : :fixnum) (rng-step : :fixnum)
                                        (ckpt-pos : :fixnum) (ckpt-dfa : :fixnum)
                                        (ckpt-rng : :fixnum)
                                        (committed-out-pos : :fixnum)
                                        (prev-ext-effects : :fixnum)
                                        (new-ext-effects : :fixnum))
  => :boolean
  (and (fx>= committed-out-pos 0)
       (fx>= ckpt-pos 0)
       (fx>= ckpt-dfa 0)
       (fx>= ckpt-rng 0)
       (fx>= prev-ext-effects 0)
       (fx= kv-pos ckpt-pos)
       (fx= ssm-pos ckpt-pos)
       (fx= dfa-st ckpt-dfa)
       (fx= rng-step ckpt-rng)
       (fx<= committed-out-pos kv-pos)
       (fx= new-ext-effects prev-ext-effects)))

;; ============================================================================
;; 5. Pure Built-In Candidate Extractors & Deterministic Verifiers
;; ============================================================================

(def (extract-fenced-code-block (text : :string))
  => :string
  (let ((i0 (%str-find-from text "```" 0)))
    (if (fx< i0 0)
      (%str-trim text)
      (let* ((nl (%str-find-from text "\n" (fx+ i0 3)))
             (body-start (if (fx>= nl 0) (fx+ nl 1) (fx+ i0 3)))
             (i1 (%str-find-from text "```" body-start)))
        (if (fx>= i1 body-start)
          (%str-trim (substring text body-start i1))
          (%str-trim (substring text body-start (string-length text))))))))

(def (%extract-json-slice (text : :string))
  => :string
  (let* ((t (%str-trim text))
         (n (string-length t))
         (lo (let lp ((i 0 :- :fixnum))
               => :fixnum
               (cond ((fx>= i n) -1)
                     ((char=? (string-ref t i) #\{) i)
                     (else (lp (fx+ i 1))))))
         (hi (let lp ((j (fx- n 1) :- :fixnum))
               => :fixnum
               (cond ((fx< j 0) -1)
                     ((char=? (string-ref t j) #\}) j)
                     (else (lp (fx- j 1)))))))
    (if (and (fx>= lo 0) (fx>= hi lo))
      (substring t lo (fx+ hi 1))
      t)))

;; Pure deterministic built-in verifier.
;; Returns `(values passed? reward diagnostic hint-ban-substr)`.
(def (verify-candidate-builtin (vspec : verifier-spec) (text : :string))
  (using (v vspec :- verifier-spec)
    (cond
     ((string=? v.kind "none")
      (values #t 1.0 "ok" #f))
     ((or (string=? v.kind "json_object") (string=? v.kind "json_schema_keys"))
      (let* ((slice (%extract-json-slice text))
             (parsed (with-catch %program-ir-core-record-fault-false!
                                 (lambda () (string->json slice %pir-json-opts)))))
        (cond
         ((not (hash-table? parsed))
          (values #f 0.0 "json_parse_failed" #f))
         (else
          (let ((missing
                 (let lp ((ks v.required-keys :- :list) (acc '() :- :list))
                   => :list
                   (if (null? ks)
                     (reverse acc)
                     (let ((k (:- (car ks) :string)))
                       (lp (cdr ks) (if (hash-key? parsed k) acc (cons k acc))))))))
            (if (null? missing)
              (let ((bad-forb
                     (let lp ((fs v.forbid-substrings :- :list))
                       (cond ((null? fs) #f)
                             ((%str-contains? text (:- (car fs) :string) #t) (car fs))
                             (else (lp (cdr fs)))))))
                (if bad-forb
                  (values #f 0.0 (string-append "forbidden_substring:" bad-forb) bad-forb)
                  (values #t 1.0 "json_verified" #f)))
              (values #f 0.0 (string-append "missing_keys:" (car missing)) #f)))))))
     ((string=? v.kind "contains_all")
      (let ((miss-req
             (let lp ((rs v.contains-all :- :list))
               (cond ((null? rs) #f)
                     ((not (%str-contains? text (:- (car rs) :string) #t)) (car rs))
                     (else (lp (cdr rs))))))
            (hit-forb
             (let lp ((fs v.forbid-substrings :- :list))
               (cond ((null? fs) #f)
                     ((%str-contains? text (:- (car fs) :string) #t) (car fs))
                     (else (lp (cdr fs)))))))
        (cond
         (hit-forb (values #f 0.0 (string-append "forbidden_substring:" hit-forb) hit-forb))
         (miss-req (values #f 0.0 (string-append "missing_substring:" miss-req) #f))
         (else (values #t 1.0 "contains_all_verified" #f)))))
     ((string=? v.kind "forbid_substrings")
      (let ((hit-forb
             (let lp ((fs v.forbid-substrings :- :list))
               (cond ((null? fs) #f)
                     ((%str-contains? text (:- (car fs) :string) #t) (car fs))
                     (else (lp (cdr fs)))))))
        (if hit-forb
          (values #f 0.0 (string-append "forbidden_substring:" hit-forb) hit-forb)
          (values #t 1.0 "forbid_substrings_verified" #f))))
     (else
      (values #f 0.0 (string-append "requires_runtime_verifier:" v.kind) #f)))))
