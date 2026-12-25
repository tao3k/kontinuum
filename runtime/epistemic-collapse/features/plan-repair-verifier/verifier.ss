;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Async Parallel Program Verifier Pipeline
;;; (`runtime/epistemic-collapse/features/plan-repair-verifier/verifier.ss`).
;;;
;;; Executes built-in structural/policy verifiers (JSON, required keys,
;;; substrings, Byte-DFA regex) and explicitly opted-in external sandboxed
;;; verifiers (`sqlite3 :memory:` and isolated `python3 -I -S` unittests
;;; gated behind `KONTINUUM_ALLOW_EXTERNAL_VERIFIER=1`), optionally fanned out
;;; across an injected `CandidateParallelExecutorIface`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-env-get host-process-resolve-executable host-process-run-capture)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export external-verifier-allowed?
        verify-single-candidate
        verify-candidates-parallel!
        program-verifier-metrics
        reset-program-verifier-metrics!
        make-program-verifier-iface plan-repair-verifier-verifier-fault-count reset-plan-repair-verifier-verifier-fault-count!)
(def *plan-repair-verifier-verifier-fault-count* (make-atomic-fxbox 0)) (def (plan-repair-verifier-verifier-fault-count) => :fixnum (atomic-fxbox-ref *plan-repair-verifier-verifier-fault-count* (memory-order acquire))) (def (reset-plan-repair-verifier-verifier-fault-count!) => :void (atomic-fxbox-set! *plan-repair-verifier-verifier-fault-count* 0 (memory-order release)) (void)) (def (%plan-repair-verifier-verifier-record-fault-mv-regex-err! _e) (atomic-fxbox-fetch-add! *plan-repair-verifier-verifier-fault-count* 1 (memory-order relaxed)) (values #f 0.0 "regex_compile_error" #f))

(def %pv-total             (make-atomic-fxbox 0))
(def %pv-passed            (make-atomic-fxbox 0))
(def %pv-failed            (make-atomic-fxbox 0))
(def %pv-parallel-waves    (make-atomic-fxbox 0))
(def %pv-external-calls    (make-atomic-fxbox 0))
(def %pv-external-timeouts (make-atomic-fxbox 0))

(def (%pv-now-s) => :flonum
  (:- (host-clock-now-s) :flonum))

(def (%pv-string-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((fx= nlen 0) #t)
      ((fx> nlen hlen) #f)
      (else
       (let ((limit (fx- hlen nlen)))
         (let outer ((i 0 :- :fixnum))
           (cond
             ((fx> i limit) #f)
             (else
              (let inner ((j 0 :- :fixnum))
                (cond
                  ((fx>= j nlen) #t)
                  ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                   (inner (fx+ j 1)))
                  (else (outer (fx+ i 1)))))))))))))

(def (reset-program-verifier-metrics!)
  => :void
  (atomic-fxbox-set! %pv-total 0 (memory-order release))
  (atomic-fxbox-set! %pv-passed 0 (memory-order release))
  (atomic-fxbox-set! %pv-failed 0 (memory-order release))
  (atomic-fxbox-set! %pv-parallel-waves 0 (memory-order release))
  (atomic-fxbox-set! %pv-external-calls 0 (memory-order release))
  (atomic-fxbox-set! %pv-external-timeouts 0 (memory-order release))
  (void))

(def (program-verifier-metrics)
  (hash ("external_verifier_allowed" (external-verifier-allowed?))
        ("verifications_total" (atomic-fxbox-ref %pv-total (memory-order acquire)))
        ("verifications_passed" (atomic-fxbox-ref %pv-passed (memory-order acquire)))
        ("verifications_failed" (atomic-fxbox-ref %pv-failed (memory-order acquire)))
        ("parallel_verify_waves" (atomic-fxbox-ref %pv-parallel-waves (memory-order acquire)))
        ("external_verify_calls" (atomic-fxbox-ref %pv-external-calls (memory-order acquire)))
        ("external_verify_timeouts" (atomic-fxbox-ref %pv-external-timeouts (memory-order acquire)))))

(def (external-verifier-allowed?)
  => :boolean
  (let ((v (host-env-get "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" #f)))
    (and (string? v) (or (string=? v "1") (string=? v "true")))))

;; Run a short-lived isolated subprocess with stdin payload and strict timeout.
;; Returns `(values exit-code stdout-str timed-out?)`.
(def (%run-isolated-subprocess (exe-path : :string)
                               (args : :list)
                               (stdin-str : :string)
                               (timeout-ms : :fixnum))
  (let-values (((rc out to?)
                (host-process-run-capture exe-path args
                                          stdin-str: stdin-str
                                          stderr-to-stdout?: #t
                                          timeout-ms: timeout-ms)))
    (if to?
      (values -1 "verifier_timeout" #t)
      (values rc out #f))))

(def (%verify-regex-match (pattern : :string) (text : :string))
  (with-catch
    %plan-repair-verifier-verifier-record-fault-mv-regex-err!
    (lambda ()
      (let ((dfa (compile-regex->c-dfa (parse-regex-string pattern))))
        (unwind-protect
          (if (fx= (byte-dfa-match-utf8 dfa text) 1)
            (values #t 1.0 "regex_verified" #f)
            (values #f 0.0 "regex_mismatch" #f))
          (emmu-dfa-destroy! dfa))))))

(def (%verify-sqlite-readonly (vspec : verifier-spec) (text : :string))
  (if (not (external-verifier-allowed?))
    (values #f 0.0 "external_verifier_disabled" #f)
    (using (v vspec :- verifier-spec)
      (atomic-fxbox-fetch-add! %pv-external-calls 1 (memory-order relaxed))
      (let* ((cand (extract-fenced-code-block text))
             (script (string-append
                       ".bail on\n"
                       (or v.sql-setup "") "\n"
                       cand "\n"
                       (or v.sql-assert-query "") "\n")))
        (let ((exe (host-process-resolve-executable "sqlite3")))
          (if (not exe)
            (values #f 0.0 "sqlite_executable_unavailable" #f)
            (let-values (((rc out to?)
                          (%run-isolated-subprocess exe '(":memory:") script v.timeout-ms)))
              (cond
               (to?
                (atomic-fxbox-fetch-add! %pv-external-timeouts 1 (memory-order relaxed))
                (values #f 0.0 "sqlite_timeout" #f))
               ((not (fx= rc 0))
                (values #f 0.0 (string-append "sqlite_error:" out) #f))
               ((and v.sql-expect-substr (fx> (string-length v.sql-expect-substr) 0)
                     (not (%pv-string-contains? out v.sql-expect-substr)))
                (values #f 0.0 (string-append "sqlite_assert_mismatch:" out) #f))
               (else
                (values #t 1.0 "sqlite_verified" #f))))))))))

(def (%verify-python-unittest (vspec : verifier-spec) (text : :string))
  (if (not (external-verifier-allowed?))
    (values #f 0.0 "external_verifier_disabled" #f)
    (using (v vspec :- verifier-spec)
      (atomic-fxbox-fetch-add! %pv-external-calls 1 (memory-order relaxed))
      (let* ((cand (extract-fenced-code-block text))
             (script (string-append cand "\n\n" (or v.python-test-harness "") "\n")))
        (let ((exe (host-process-resolve-executable "python3")))
          (if (not exe)
            (values #f 0.0 "python_executable_unavailable" #f)
            (let-values (((rc out to?)
                          (%run-isolated-subprocess exe '("-I" "-S" "-") script v.timeout-ms)))
              (cond
               (to?
                (atomic-fxbox-fetch-add! %pv-external-timeouts 1 (memory-order relaxed))
                (values #f 0.0 "python_timeout" #f))
               ((not (fx= rc 0))
                (values #f 0.0 (string-append "python_test_failed:" out) #f))
               (else
                (values #t 1.0 "python_verified" #f))))))))))

;; Verify a single candidate string against `vspec`.
;; Returns `#(passed? reward diagnostic hint-ban-substr elapsed-ms)`.
(def (verify-single-candidate (vspec : verifier-spec) (text : :string))
  => :vector
  (let ((t0 (%pv-now-s)))
    (using (v vspec :- verifier-spec)
      (let-values (((ok? rew diag hint)
                    (cond
                     ((string=? v.kind "regex_match")
                      (%verify-regex-match (or v.regex-pattern "") text))
                     ((string=? v.kind "sql_readonly")
                      (%verify-sqlite-readonly v text))
                     ((string=? v.kind "python_unittest")
                      (%verify-python-unittest v text))
                     (else
                      (verify-candidate-builtin v text)))))
        (let ((ms (* (- (%pv-now-s) t0) 1000.0)))
          (atomic-fxbox-fetch-add! %pv-total 1 (memory-order relaxed))
          (if ok?
            (atomic-fxbox-fetch-add! %pv-passed 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! %pv-failed 1 (memory-order relaxed)))
          (vector ok? rew diag hint ms))))))

;; Verify a vector of `K` candidate strings, dispatching across `executor` when
;; supplied and falling back cleanly to sequential evaluation otherwise.
;; Returns a vector of `K` result vectors
;; `#(passed? reward diagnostic hint-ban-substr elapsed-ms)`.
(def (verify-candidates-parallel! (vspec : verifier-spec)
                                  (texts-vec : :vector)
                                  (max-workers : :fixnum := -1)
                                  (executor :? CandidateParallelExecutorIface := #f))
  => :vector
  (let* ((n   (vector-length texts-vec))
         (out (make-vector n #f)))
    (when (fx> n 0)
      (if executor
        (let* ((eff-w (if (fx> max-workers 0)
                        max-workers
                        (CandidateParallelExecutorIface-pool-workers executor)))
               (w (if (or (fx= n 1) (fx<= eff-w 1))
                    1
                    (CandidateParallelExecutorIface-adaptive-worker-count executor n 2 eff-w)))
               (ran-p?
                (CandidateParallelExecutorIface-parallel-range!
                  executor 'verifier n
                  (lambda (_tid _sbuf lo hi)
                    (let lp ((i lo :- :fixnum))
                      (when (fx< i hi)
                        (vector-set! out i (verify-single-candidate vspec (:- (vector-ref texts-vec i) :string)))
                        (lp (fx+ i 1)))))
                  2 w)))
          (when ran-p?
            (atomic-fxbox-fetch-add! %pv-parallel-waves 1 (memory-order relaxed))))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i n)
            (vector-set! out i (verify-single-candidate vspec (:- (vector-ref texts-vec i) :string)))
            (lp (fx+ i 1))))))
    out))

;; Concrete `:std/interface` implementation for `ProgramVerifierIface`.
(defstruct program-verifier-adapter () final: #t)

(defmethod {external-allowed? program-verifier-adapter}
  (lambda (_self)
    (external-verifier-allowed?)))

(defmethod {verify-single program-verifier-adapter}
  (lambda (_self (vspec : verifier-spec) (text : :string))
    (verify-single-candidate vspec text)))

(defmethod {verify-batch! program-verifier-adapter}
  (lambda (_self (vspec : verifier-spec) (texts-vec : :vector)
                 (max-workers : :fixnum) (executor :? CandidateParallelExecutorIface))
    (verify-candidates-parallel! vspec texts-vec max-workers executor)))

(defmethod {metrics program-verifier-adapter}
  (lambda (_self)
    (program-verifier-metrics)))

(defmethod {reset-metrics! program-verifier-adapter}
  (lambda (_self)
    (reset-program-verifier-metrics!)))

(def (make-program-verifier-iface)
  (ProgramVerifierIface (make-program-verifier-adapter)))
