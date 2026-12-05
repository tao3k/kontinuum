#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative True-SMP Formal Verification Driver powered by
;;; `tao3k/agentic-ai-lab/modules/funflow/durable-dag`:
;;;   - Models every Quint spec/adversarial suite, Lean 4 zero-import proof,
;;;     and CBMC baseline/negative-mutant check as an atomic `FunflowNode.`
;;;     (`PureCAS.`) validated via Tarjan SCC (`funflow-dag-build`).
;;;   - Uses `ParallelFrontierStrategy.` + `funflow-resume-plan` +
;;;     `strategy-admit-frontier` to execute ready verification leaves in
;;;     parallel across Gambit True-SMP worker threads (`-:pN`).
;;;   - Enforces explicit per-node watchdog timeouts via direct `open-process`
;;;     (no subshell) + non-blocking stdout/stderr drain + `SIGKILL` cleanup.
;;;   - Persists passing node receipts in a crash-atomic SHA-256 content-
;;;     addressed store (`.cache/formal-cas/`) keyed by tool version, flags,
;;;     and transitive source/header content hashes (`--no-cache` forces cold).

(import (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :gerbil/expander
                 import-module
                 module-context-export
                 module-context-ns
                 module-export-name)
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        (only-in :std/list/list filter find every)
        (only-in :std/os/signal kill SIGKILL)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-resume-plan
                 strategy-admit-frontier
                 funflow-canonical-sha256))

(export main)

;;; ── Minimal Portable String / File Helpers (Zero Fragile Stdlib Deps) ──

(def (ws-char? c)
  (or (char=? c #\space) (char=? c #\tab) (char=? c #\return) (char=? c #\newline)))

(def (str-trim s)
  (let* ((n (string-length s))
         (i (let lp ((k 0)) (if (and (< k n) (ws-char? (string-ref s k))) (lp (+ k 1)) k)))
         (j (let lp ((k n)) (if (and (> k i) (ws-char? (string-ref s (- k 1)))) (lp (- k 1)) k))))
    (substring s i j)))

(def (str-prefix? pre s)
  (let ((pl (string-length pre)) (sl (string-length s)))
    (and (<= pl sl) (string=? (substring s 0 pl) pre))))

(def (str-suffix? suf s)
  (let ((fl (string-length suf)) (sl (string-length s)))
    (and (<= fl sl) (string=? (substring s (- sl fl) sl) suf))))

(def (str-index-of s sub (start 0))
  (let ((sl (string-length s)) (nl (string-length sub)))
    (cond
     ((= nl 0) start)
     ((> (+ start nl) sl) #f)
     (else
      (let lp ((i start))
        (cond
         ((> (+ i nl) sl) #f)
         ((string=? (substring s i (+ i nl)) sub) i)
         (else (lp (+ i 1)))))))))

(def (str-split-ws s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (let ((start (let skip ((k i))
                     (if (and (< k n) (ws-char? (string-ref s k))) (skip (+ k 1)) k))))
        (if (>= start n)
          (reverse acc)
          (let ((end (let scan ((k start))
                       (if (and (< k n) (not (ws-char? (string-ref s k)))) (scan (+ k 1)) k))))
            (lp end (cons (substring s start end) acc))))))))

(def (str-split-char s ch)
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((= i n) (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) ch)
        (lp (+ i 1) (+ i 1) (cons (substring s start i) acc)))
       (else (lp (+ i 1) start acc))))))

(def (str-replace-char s from to)
  (let* ((n (string-length s)) (out (make-string n)))
    (let lp ((i 0))
      (when (< i n)
        (let ((c (string-ref s i)))
          (string-set! out i (if (char=? c from) to c)))
        (lp (+ i 1))))
    out))

(def (str-join sep xs)
  (if (null? xs)
    ""
    (let lp ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest) acc (lp (cdr rest) (string-append acc sep (car rest)))))))

(def (sort-strings xs) (list-sort string<? xs))

(def (read-lines-file path)
  (call-with-input-file path
    (lambda (port)
      (let lp ((acc '()))
        (let ((ln (read-line port)))
          (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))))

(def (file-sha256-cached path cache mu)
  (mutex-lock! mu)
  (let ((hit (hash-get cache path)))
    (mutex-unlock! mu)
    (or hit
        (let* ((sz (file-size path))
               (buf (make-u8vector sz))
               (_ (call-with-input-file (list path: path)
                    (lambda (in)
                      (when (> sz 0) (read-subu8vector buf 0 sz in)))))
               (dig (string-append "sha256:" (hex-encode (sha256 buf)))))
          (mutex-lock! mu)
          (hash-put! cache path dig)
          (mutex-unlock! mu)
          dig))))

(def (dir-sorted-entries dir)
  (if (and (file-exists? dir) (eq? (file-type dir) 'directory))
    (sort-strings (directory-files dir))
    '()))

(def (find-exe name)
  (let ((path-env (getenv "PATH" "")))
    (let lp ((dirs (str-split-char path-env #\:)))
      (if (null? dirs)
        #f
        (let ((cand (string-append (car dirs) "/" name)))
          (if (and (file-exists? cand) (eq? (file-type cand) 'regular))
            cand
            (lp (cdr dirs))))))))

(def (vm-procs)
  (with-catch (lambda (_) 1) (lambda () (##current-vm-processor-count))))

(def (now-ms) (inexact->exact (round (* (##current-time-point) 1000.0))))

(def (fmt-1dp x)
  (let* ((tenths (inexact->exact (round (* x 10.0))))
         (whole (quotient tenths 10))
         (frac (abs (remainder tenths 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (fmt-sec ms) (fmt-1dp (/ ms 1000.0)))

;;; ── Direct Child Process Execution with Watchdog Timeout & Pipe Drain ──

(def (append-tail! tail-box line max-lines)
  (let ((cur (cons line (unbox tail-box))))
    (set-box! tail-box (if (> (length cur) (* max-lines 2))
                         (let take ((k max-lines) (xs cur) (acc '()))
                           (if (or (= k 0) (null? xs)) (reverse acc)
                               (take (- k 1) (cdr xs) (cons (car xs) acc))))
                         cur))))

(def (take-last-lines rev-lines n)
  (let lp ((k n) (xs rev-lines) (acc '()))
    (if (or (= k 0) (null? xs)) acc (lp (- k 1) (cdr xs) (cons (car xs) acc)))))

(def (run-process-bounded exe args timeout-s)
  (let* ((t0 (now-ms))
         (p (open-process (list path: exe
                                arguments: args
                                stdin-redirection: #f
                                stdout-redirection: #t
                                stderr-redirection: #t)))
         (tail-box (box '()))
         (reader (thread-start!
                  (make-thread
                   (lambda ()
                     (with-catch void
                       (lambda ()
                         (let lp ()
                           (let ((ln (read-line p)))
                             (unless (eof-object? ln)
                               (append-tail! tail-box ln 30)
                               (lp))))))))))
         (raw (process-status p (max 0.05 timeout-s) 'timeout)))
    (cond
     ((eq? raw 'timeout)
      (with-catch void (lambda () (kill (process-pid p) SIGKILL)))
      (with-catch void (lambda () (process-status p 2.0 #f)))
      (with-catch void (lambda () (close-port p)))
      (with-catch void (lambda () (thread-join! reader 1.0)))
      (list 'timeout -9 (- (now-ms) t0) (take-last-lines (unbox tail-box) 25)))
     (else
      (with-catch void (lambda () (thread-join! reader 2.0)))
      (with-catch void (lambda () (close-port p)))
      (let* ((sig (bitwise-and raw 127))
             (code (if (= sig 0) (arithmetic-shift raw -8) (- sig))))
        (list 'exited code (- (now-ms) t0) (take-last-lines (unbox tail-box) 25)))))))

(def (run-cmd-sequence cmds timeout-s)
  ;; Each cmd in `cmds` is `(list exe args expected-rc)`.
  (let ((deadline (+ (now-ms) (inexact->exact (round (* timeout-s 1000.0)))))
        (t0 (now-ms)))
    (let lp ((rest cmds) (last-tail '()) (last-rc 0))
      (if (null? rest)
        (list 'ok last-rc (- (now-ms) t0) last-tail)
        (let* ((rem-s (/ (max 10 (- deadline (now-ms))) 1000.0))
               (spec (car rest))
               (exe (car spec))
               (args (cadr spec))
               (exp-rc (caddr spec))
               (res (run-process-bounded exe args rem-s))
               (kind (car res))
               (rc (cadr res))
               (tail (cadddr res)))
          (cond
           ((eq? kind 'timeout)
            (list 'timeout rc (- (now-ms) t0) tail))
           ((not (= rc exp-rc))
            (list 'failed rc (- (now-ms) t0) tail))
           (else
            (lp (cdr rest) tail rc))))))))

(def (tool-version-string exe args)
  (if (not exe)
    "missing"
    (let* ((res (run-process-bounded exe args 5.0))
           (tail (cadddr res)))
      (if (pair? tail) (str-trim (car tail)) "unknown"))))

;;; ── Exact Source / Include Discovery for Quint, Lean 4, and CBMC ──

(def (extract-c-local-includes path)
  (let ((out '()))
    (for-each
     (lambda (ln)
       (let ((t (str-trim ln)))
         (when (str-prefix? "#include" t)
           (let ((q1 (str-index-of t "\"")))
             (when q1
               (let ((q2 (str-index-of t "\"" (+ q1 1))))
                 (when q2
                   (set! out (cons (substring t (+ q1 1) q2) out)))))))))
     (read-lines-file path))
    (reverse out)))

(def (resolve-c-include inc dir)
  (let lp ((bases (list dir "csrc/include" "csrc/core")))
    (if (null? bases)
      #f
      (let ((cand (string-append (car bases) "/" inc)))
        (if (file-exists? cand) cand (lp (cdr bases)))))))

(def (collect-c-transitive-files harness-path)
  (let ((visited (make-hash-table)))
    (let dfs ((p harness-path))
      (unless (hash-key? visited p)
        (hash-put! visited p #t)
        (let ((dir (path-directory p)))
          (for-each
           (lambda (inc)
             (let ((resolved (resolve-c-include inc dir)))
               (when resolved (dfs resolved))))
           (extract-c-local-includes p)))))
    (sort-strings (map car (hash->list visited)))))

(def (extract-cbmc-directive lines marker)
  (let lp ((xs lines))
    (if (null? xs)
      '()
      (let ((idx (str-index-of (car xs) marker)))
        (if idx
          (str-split-ws (substring (car xs) (+ idx (string-length marker)) (string-length (car xs))))
          (lp (cdr xs)))))))

(def (qnt-has-run? lines)
  (and (find (lambda (ln)
               (let ((t (str-trim ln)))
                 (and (str-prefix? "run" t)
                      (> (string-length t) 3)
                      (ws-char? (string-ref t 3)))))
             lines)
       #t))

(def (ident-char? c)
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))

(def (qnt-standalone-invariant lines)
  (let ((found #f))
    (for-each
     (lambda (ln)
       (let ((t (str-trim ln)))
         (when (and (str-prefix? "val" t) (> (string-length t) 3) (ws-char? (string-ref t 3)))
           (let* ((rest (str-trim (substring t 3 (string-length t))))
                  (end (let lp ((k 0) (n (string-length rest)))
                         (if (and (< k n) (ident-char? (string-ref rest k))) (lp (+ k 1) n) k)))
                  (name (substring rest 0 end)))
             (when (or (string=? name "invAll")
                       (string=? name "allSafetyInvariants")
                       (string=? name "noDeadlockOrRaceInv")
                       (and (> (string-length name) 9) (str-suffix? "SafetyInv" name)))
               (set! found name))))))
     lines)
    found))

(def (lean-has-import? lines)
  (and (find (lambda (ln) (str-prefix? "import " ln)) lines) #t))

(def (hash-input-files files sha-cache sha-mu)
  (funflow-canonical-sha256
   (map (lambda (f) (cons f (file-sha256-cached f sha-cache sha-mu)))
        (sort-strings files))))

;;; ── Declarative Spec Table Builder -> FunFlow DAG Nodes ──

(def (make-task-record id family role timeout-s cmds exp-rc input-files env-dig sha-cache sha-mu)
  (let* ((in-dig (hash-input-files input-files sha-cache sha-mu))
         (code-dig (funflow-canonical-sha256 (list id family role cmds exp-rc)))
         (node (funflow-dag-node id
                                 needs: '()
                                 source-cut: "kontinuum-formal.v1"
                                 step-code-digest: code-dig
                                 env-digest: env-dig
                                 input-digest: in-dig
                                 effect-class: PureCAS.)))
    (.o bind-these: #f
        id: id
        family: family
        role: role
        timeout-s: timeout-s
        cmds: cmds
        expected-rc: exp-rc
        node: node)))

(def (discover-quint-tasks quint-exe q-ver q-steps q-samples timeout-s sha-cache sha-mu)
  (let ((env-dig (funflow-canonical-sha256 (list 'quint q-ver q-steps q-samples)))
        (tasks '()))
    (for-each
     (lambda (dir-name)
       (let ((dir (string-append "dev/proofs/quint/" dir-name)))
         (when (eq? (file-type dir) 'directory)
           (let* ((snake (str-replace-char dir-name #\- #\_))
                  (main-f (string-append dir "/" snake ".qnt"))
                  (adv-f (string-append dir "/" snake "_adversarial.qnt"))
                  (all-qnts (map (lambda (f) (string-append dir "/" f))
                                 (filter (lambda (f) (str-suffix? ".qnt" f))
                                         (dir-sorted-entries dir)))))
             (when (file-exists? main-f)
               (let ((id (string->symbol (string-append "quint/sim/" dir-name)))
                     (cmds (list (list quint-exe (list "typecheck" main-f) 0)
                                 (list quint-exe (list "run" "--invariant=invAll"
                                                       (string-append "--max-steps=" q-steps)
                                                       (string-append "--max-samples=" q-samples)
                                                       main-f) 0))))
                 (set! tasks (cons (make-task-record id 'quint 'sim timeout-s cmds 0 all-qnts env-dig sha-cache sha-mu) tasks))))
             (when (file-exists? adv-f)
               (let ((id (string->symbol (string-append "quint/adv/" dir-name)))
                     (cmds (list (list quint-exe (list "typecheck" adv-f) 0)
                                 (list quint-exe (list "test" adv-f) 0))))
                 (set! tasks (cons (make-task-record id 'quint 'adv timeout-s cmds 0 all-qnts env-dig sha-cache sha-mu) tasks))))))))
     (dir-sorted-entries "dev/proofs/quint"))
    ;; These two families import one another. Unimported cases only depend on their own file.
    (let* ((families '("transactional-plan-rollback" "async-metal-pipeline"))
           (related (apply append
                      (map (lambda (family)
                             (let ((dir (string-append "dev/proofs/quint/" family)))
                               (map (lambda (f) (string-append dir "/" f))
                                    (filter (lambda (f) (str-suffix? ".qnt" f)) (dir-sorted-entries dir)))))
                           families))))
      (for-each
       (lambda (family)
         (let* ((dir (string-append "dev/proofs/quint/" family))
                (main (str-replace-char family #\- #\_))
                (files (filter (lambda (f) (str-suffix? ".qnt" f)) (dir-sorted-entries dir))))
           (for-each
            (lambda (bn)
              (unless (or (string=? bn (string-append main ".qnt"))
                          (string=? bn (string-append main "_adversarial.qnt")))
                (let* ((f (string-append dir "/" bn))
                       (lines (read-lines-file f)))
                   (when (qnt-has-run? lines)
                     (let* ((stem (substring bn 0 (- (string-length bn) 4)))
                            (weight? (string=? stem "weight_window_decisions"))
                            (deps (if (find (lambda (line) (str-prefix? "import " (str-trim line))) lines) related (list f)))
                            (mutations "dev/proofs/quint/check_shared_syntax_mutations.py")
                            (inv (qnt-standalone-invariant lines))
                            (id (string->symbol (string-append
                                  (if (string=? family "transactional-plan-rollback") "quint/standalone/" "quint/async-metal-pipeline/") stem)))
                            (base-cmds (list (list quint-exe (list "typecheck" f) 0)
                                             (if weight?
                                               (list (or (find-exe "python3") (error "python3 required for weight-window mutations"))
                                                     (list mutations "--weight-window") 0)
                                               (list quint-exe (list "test" f) 0))))
                            (cmds (if inv
                                    (append base-cmds
                                            (list (list quint-exe
                                                        (list "run" (string-append "--invariant=" inv)
                                                              (string-append "--max-steps=" q-steps)
                                                              (string-append "--max-samples=" q-samples)
                                                              f) 0)))
                                    base-cmds))
                            (role (if inv 'standalone-adv-sim 'standalone-adv)))
                       (set! tasks (cons (make-task-record id 'quint role timeout-s cmds 0 (if weight? (cons mutations deps) deps) env-dig sha-cache sha-mu) tasks)))))))
            files)))
       families))
    (reverse tasks)))

(def (discover-lean-tasks lean-exe l-ver timeout-s sha-cache sha-mu)
  (let ((env-dig (funflow-canonical-sha256 (list 'lean l-ver "-DwarningAsError=true")))
        (tasks '()))
    (for-each
     (lambda (bn)
       (when (str-suffix? ".lean" bn)
         (let* ((f (string-append "dev/proofs/lean/" bn))
                (lines (read-lines-file f)))
           (unless (lean-has-import? lines)
             (let ((id (string->symbol (string-append "lean/" (substring bn 0 (- (string-length bn) 5)))))
                   (cmds (list (list lean-exe (list "-DwarningAsError=true" f) 0))))
               (set! tasks (cons (make-task-record id 'lean 'suite timeout-s cmds 0 (list f) env-dig sha-cache sha-mu) tasks)))))))
     (dir-sorted-entries "dev/proofs/lean"))
    (reverse tasks)))

(def (discover-cbmc-tasks cbmc-exe c-ver timeout-s sha-cache sha-mu)
  (let ((env-dig (funflow-canonical-sha256 (list 'cbmc c-ver)))
        (tasks '()))
    (for-each
     (lambda (dir-name)
       (let ((h (string-append "dev/proofs/cbmc/" dir-name "/harness.c")))
         (when (file-exists? h)
           (let* ((lines (read-lines-file h))
                  (flags (extract-cbmc-directive lines "CBMC_FLAGS:"))
                  (mutants (extract-cbmc-directive lines "CBMC_MUTANTS:"))
                  (deps (collect-c-transitive-files h))
                  (base-id (string->symbol (string-append "cbmc/" dir-name "/baseline")))
                  (base-args (append (list "-I" "csrc/include" "-I" "csrc/core") flags (list h))))
             (set! tasks (cons (make-task-record base-id 'cbmc 'baseline timeout-s
                                                 (list (list cbmc-exe base-args 0)) 0 deps env-dig sha-cache sha-mu)
                               tasks))
             (for-each
              (lambda (m)
                (let ((mid (string->symbol (string-append "cbmc/" dir-name "/mutant/" m)))
                      (margs (append (list "-I" "csrc/include" "-I" "csrc/core" (string-append "-D" m))
                                     flags (list h))))
                  (set! tasks (cons (make-task-record mid 'cbmc 'mutant timeout-s
                                                      (list (list cbmc-exe margs 10)) 10 deps env-dig sha-cache sha-mu)
                                    tasks))))
              mutants)))))
     (dir-sorted-entries "dev/proofs/cbmc"))
    (reverse tasks)))

;;; ── Declarative Interface-Mounted FunFlow Proof Loader (ADR-0045) ──

;; Dynamically loads `dev/proofs/quint/<unit>/interface.ss` directly from source
;; (zero `init.ss` overhead, zero `dev/` build-graph coupling) and extracts its
;; sealed pure-functional `core.exports.funflow` object if present.
(def (load-interface-funflow unit-name)
  (let ((iface-path (string-append "dev/proofs/quint/" unit-name "/interface.ss")))
    (if (not (file-exists? iface-path))
      #f
      (with-catch
       (lambda (_e) #f)
       (lambda ()
         (let* ((mod (import-module iface-path #t #t))
                (ns0 (module-context-ns mod))
                (ns  (if (symbol? ns0) (symbol->string ns0) ns0)))
           (let lp ((exps (module-context-export mod)))
             (if (null? exps)
               #f
               (let* ((sym (string->symbol
                            (string-append ns "#" (symbol->string (module-export-name (car exps))))))
                      (val (with-catch (lambda (_) #f) (lambda () (eval sym)))))
                 (if (and (object? val)
                          (.slot? val 'core)
                          (let ((core (.ref val 'core)))
                            (and (object? core)
                                 (.slot? core 'exports)
                                 (let ((ex (.ref core 'exports)))
                                   (and (object? ex) (.slot? ex 'funflow))))))
                   (.ref (.ref (.ref val 'core) 'exports) 'funflow)
                   (lp (cdr exps))))))))))))

(def (discover-interface-funflows)
  (let ((out '()))
    (for-each
     (lambda (dir-name)
       (let ((iface (string-append "dev/proofs/quint/" dir-name "/interface.ss")))
         (when (and (file-exists? iface)
                    (find (lambda (ln) (str-index-of ln "funflow:")) (read-lines-file iface)))
           (let ((ff (load-interface-funflow dir-name)))
             (when ff (set! out (cons ff out)))))))
     (dir-sorted-entries "dev/proofs/quint"))
    (reverse out)))

(def (expand-interface-funflow-tasks ff quint-exe q-ver q-steps q-samples q-tmo
                                     lean-exe l-ver l-tmo cbmc-exe c-ver c-tmo
                                     sha-cache sha-mu)
  (let* ((q-env (funflow-canonical-sha256 (list 'quint q-ver q-steps q-samples)))
         (l-env (funflow-canonical-sha256 (list 'lean l-ver "-DwarningAsError=true")))
         (c-env (funflow-canonical-sha256 (list 'cbmc c-ver)))
         (id-str (symbol->string (.ref ff 'identity)))
         (q-dir (string-append "dev/proofs/quint/" id-str))
         (all-qnts (map (lambda (f) (string-append q-dir "/" f))
                        (filter (lambda (f) (str-suffix? ".qnt" f))
                                (dir-sorted-entries q-dir))))
         (tasks '()))
    (for-each
     (lambda (sp)
       (let ((fam (.ref sp 'family))
             (role (.ref sp 'role))
             (file (.ref sp 'file))
             (nid (.ref sp 'id)))
         (cond
          ((and (eq? fam 'quint) (eq? role 'sim) quint-exe (file-exists? file))
           (let ((inv (or (.ref sp 'invariant) "invAll")))
             (set! tasks
               (cons (make-task-record nid 'quint 'sim q-tmo
                                       (list (list quint-exe (list "typecheck" file) 0)
                                             (list quint-exe (list "run" (string-append "--invariant=" inv)
                                                                   (string-append "--max-steps=" q-steps)
                                                                   (string-append "--max-samples=" q-samples)
                                                                   file) 0))
                                       0 (if (pair? all-qnts) all-qnts (list file))
                                       q-env sha-cache sha-mu)
                     tasks))))
          ((and (eq? fam 'quint) (eq? role 'adv) quint-exe (file-exists? file))
           (set! tasks
             (cons (make-task-record nid 'quint 'adv q-tmo
                                     (list (list quint-exe (list "typecheck" file) 0)
                                           (list quint-exe (list "test" file) 0))
                                     0 (if (pair? all-qnts) all-qnts (list file))
                                     q-env sha-cache sha-mu)
                   tasks)))
          ((and (eq? fam 'lean) lean-exe (file-exists? file))
           (set! tasks
             (cons (make-task-record nid 'lean 'suite l-tmo
                                     (list (list lean-exe (list "-DwarningAsError=true" file) 0))
                                     0 (list file) l-env sha-cache sha-mu)
                   tasks)))
          ((and (eq? fam 'cbmc) cbmc-exe (file-exists? file))
           (let* ((lines (read-lines-file file))
                  (flags (extract-cbmc-directive lines "CBMC_FLAGS:"))
                  (mutants (extract-cbmc-directive lines "CBMC_MUTANTS:"))
                  (deps (collect-c-transitive-files file))
                  (cname (let ((s (symbol->string nid)))
                           (if (str-prefix? "cbmc/" s) (substring s 5 (string-length s)) s)))
                  (base-id (string->symbol (string-append "cbmc/" cname "/baseline")))
                  (base-args (append (list "-I" "csrc/include" "-I" "csrc/core") flags (list file))))
             (set! tasks
               (cons (make-task-record base-id 'cbmc 'baseline c-tmo
                                       (list (list cbmc-exe base-args 0))
                                       0 deps c-env sha-cache sha-mu)
                     tasks))
             (for-each
              (lambda (m)
                (let ((mid (string->symbol (string-append "cbmc/" cname "/mutant/" m)))
                      (margs (append (list "-I" "csrc/include" "-I" "csrc/core" (string-append "-D" m))
                                     flags (list file))))
                  (set! tasks
                    (cons (make-task-record mid 'cbmc 'mutant c-tmo
                                            (list (list cbmc-exe margs 10))
                                            10 deps c-env sha-cache sha-mu)
                          tasks))))
              mutants))))))
     ((.ref ff 'node-specs)))
    (reverse tasks)))

;;; ── Crash-Atomic Persistent Disk CAS (FunFlow Fingerprint Keyed) ──

(def (fp->hex fp)
  (if (str-prefix? "sha256:" fp) (substring fp 7 (string-length fp)) fp))

(def (cas-node-path cas-dir fp)
  (string-append cas-dir "/nodes/" (fp->hex fp) ".ss"))

(def (ensure-dir! p)
  (unless (file-exists? p) (create-directory* p)))

(def (cas-disk-hit? cas-dir id fp)
  (let ((p (cas-node-path cas-dir fp)))
    (and (file-exists? p)
         (with-catch (lambda (_) #f)
           (lambda ()
             (let ((rec (call-with-input-file p read)))
               (and (list? rec)
                    (equal? (assq 'id rec) (cons 'id id))
                    (equal? (assq 'fingerprint rec) (cons 'fingerprint fp))
                    (equal? (assq 'status rec) '(status . ok)))))))))

(def (atomic-write-sexp! path obj nonce)
  (let ((tmp (string-append path ".tmp." (number->string nonce))))
    (with-catch
     (lambda (exn)
       (when (file-exists? tmp) (with-catch void (lambda () (delete-file tmp))))
       (raise exn))
     (lambda ()
       (call-with-output-file tmp
         (lambda (port) (write obj port) (newline port) (force-output port)))
       (rename-file tmp path)))))

;;; ── SMP Bounded Frontier Executor (ParallelFrontierStrategy.) ──

(def (execute-frontier-smp! ready-ids task-map fp-table strategy cas-dir workers)
  (let* ((mu (make-mutex 'formal-frontier))
         (cv (make-condition-variable 'formal-frontier-cv))
         (pending (map (lambda (id) (.ref (hash-ref task-map id) 'node)) ready-ids))
         (active 0)
         (nonce 0)
         (results (make-hash-table-eq))
         (done-count 0)
         (total (length ready-ids)))
    (def (launch-node! node)
      (let* ((id (.ref node 'id))
             (task (hash-ref task-map id))
             (fp (hash-ref fp-table id))
             (t-out (.ref task 'timeout-s))
             (cmds (.ref task 'cmds))
             (exp-rc (.ref task 'expected-rc)))
        (thread-start!
         (make-thread
          (lambda ()
            (let* ((res (run-cmd-sequence cmds t-out))
                   (status (car res))
                   (rc (cadr res))
                   (ms (caddr res))
                   (tail (cadddr res))
                   (rec `((id . ,id)
                          (family . ,(.ref task 'family))
                          (role . ,(.ref task 'role))
                          (status . ,status)
                          (cas-hit . #f)
                          (rc . ,rc)
                          (expected-rc . ,exp-rc)
                          (elapsed-ms . ,ms)
                          (timeout-s . ,t-out)
                          (fingerprint . ,fp))))
              (mutex-lock! mu)
              (set! nonce (+ nonce 1))
              (let ((my-nonce nonce))
                (mutex-unlock! mu)
                (when (eq? status 'ok)
                  (atomic-write-sexp! (cas-node-path cas-dir fp) rec my-nonce)))
              (mutex-lock! mu)
              (hash-put! results id (cons rec tail))
              (set! active (- active 1))
              (set! done-count (+ done-count 1))
              (cond
               ((eq? status 'timeout)
                (displayln "[TIMEOUT " (fmt-1dp t-out) "s] " id " (" (fmt-sec ms) "s)")
                (for-each (lambda (ln) (displayln "    | " ln)) tail)
                (force-output))
               ((not (eq? status 'ok))
                (displayln "[FAIL rc=" rc " exp=" exp-rc "] " id " (" (fmt-sec ms) "s)")
                (for-each (lambda (ln) (displayln "    | " ln)) tail)
                (force-output)))
              (condition-variable-broadcast! cv)
              (mutex-unlock! mu)))))))
    ;; Drive dynamic SMP slots strictly via FunFlow's `strategy-admit-frontier`!
    (mutex-lock! mu)
    (let loop ()
      (when (and (pair? pending) (< active workers))
        (let* ((slots (- workers active))
               (slot-strat (.o (:: @ strategy) max-concurrency: slots))
               (adm (strategy-admit-frontier slot-strat pending (.o)))
               (sel (.ref adm 'selected))
               (defd (.ref adm 'deferred)))
          (set! pending defd)
          (set! active (+ active (length sel)))
          (for-each launch-node! sel)))
      (when (< done-count total)
        (mutex-unlock! mu cv)
        (mutex-lock! mu)
        (loop)))
    (mutex-unlock! mu)
    results))

;;; ── CLI Argument Parser & Main Entrypoint ──

(def (env-num key default)
  (let ((v (getenv key #f)))
    (or (and v (string->number v)) default)))

(def (parse-cli args)
  (let ((scope 'all)
        (workers (max 1 (inexact->exact (round (env-num "KONTINUUM_FORMAL_WORKERS"
                                                        (env-num "GERBIL_BUILD_CORES" 8))))))
        (timeout-override #f)
        (filter-sub #f)
        (units '())
        (changed-files '())
        (no-cache? (equal? (getenv "KONTINUUM_FORMAL_NO_CACHE" "0") "1"))
        (list-only? #f)
        (q-steps (getenv "KONTINUUM_QUINT_STEPS" "25"))
        (q-samples (getenv "KONTINUUM_QUINT_SAMPLES" "2000"))
        (cas-dir (getenv "KONTINUUM_FORMAL_CAS_DIR" ".cache/formal-cas")))
    (let lp ((xs args))
      (unless (null? xs)
        (let ((a (car xs)))
          (cond
           ((string=? a "--scope") (set! scope (string->symbol (cadr xs))) (lp (cddr xs)))
           ((string=? a "--workers") (set! workers (max 1 (string->number (cadr xs)))) (lp (cddr xs)))
           ((string=? a "--timeout") (set! timeout-override (string->number (cadr xs))) (lp (cddr xs)))
           ((string=? a "--filter") (set! filter-sub (cadr xs)) (lp (cddr xs)))
           ((string=? a "--unit") (set! units (append units (str-split-char (cadr xs) #\,))) (lp (cddr xs)))
           ((string=? a "--changed-files") (set! changed-files (append changed-files (str-split-char (cadr xs) #\,))) (lp (cddr xs)))
           ((string=? a "--no-cache") (set! no-cache? #t) (lp (cdr xs)))
           ((string=? a "--list") (set! list-only? #t) (lp (cdr xs)))
           ((string=? a "--quint-steps") (set! q-steps (cadr xs)) (lp (cddr xs)))
           ((string=? a "--quint-samples") (set! q-samples (cadr xs)) (lp (cddr xs)))
           ((string=? a "--cas-dir") (set! cas-dir (cadr xs)) (lp (cddr xs)))
           (else (error "Unknown argument to verify-formal-funflow.ss" a))))))
    (.o bind-these: #f
        scope: scope workers: workers timeout-override: timeout-override
        filter-sub: filter-sub units: units changed-files: changed-files
        no-cache?: no-cache? list-only?: list-only?
        q-steps: q-steps q-samples: q-samples cas-dir: cas-dir)))

(def (main . args)
  (let* ((t-start (now-ms))
         (cfg (parse-cli args))
         (scope (.ref cfg 'scope))
         (workers (.ref cfg 'workers))
         (t-ov (.ref cfg 'timeout-override))
         (f-sub (.ref cfg 'filter-sub))
         (units (.ref cfg 'units))
         (changed-files (filter (lambda (s) (> (string-length s) 0)) (.ref cfg 'changed-files)))
         (no-cache? (.ref cfg 'no-cache?))
         (cas-dir (.ref cfg 'cas-dir))
         (q-tmo (or t-ov (env-num "KONTINUUM_QUINT_TIMEOUT" 240)))
         (l-tmo (or t-ov (env-num "KONTINUUM_LEAN_TIMEOUT" 120)))
         (c-tmo (or t-ov (env-num "KONTINUUM_CBMC_TIMEOUT" 180)))
         (unit-mode? (or (pair? units) (pair? changed-files)))
         (want-q? (or unit-mode? (memq scope '(all quint))))
         (want-l? (or unit-mode? (memq scope '(all lean))))
         (want-c? (or unit-mode? (memq scope '(all cbmc))))
         (quint-exe (and want-q? (find-exe "quint")))
         (lean-exe (and want-l? (find-exe "lean")))
         (cbmc-exe (and want-c? (find-exe "cbmc")))
         (sha-cache (make-hash-table))
         (sha-mu (make-mutex 'sha-cache)))
    (when (and want-q? (not quint-exe)) (error "quint binary not found in PATH"))
    (when (and want-l? (not lean-exe)) (error "lean binary not found in PATH"))
    (ensure-dir! (string-append cas-dir "/nodes"))
    (let* ((q-ver (if want-q? (tool-version-string quint-exe '("--version")) ""))
           (l-ver (if want-l? (tool-version-string lean-exe '("--version")) ""))
           (c-ver (if (and want-c? cbmc-exe) (tool-version-string cbmc-exe '("--version")) ""))
           (all-tasks0
            (if unit-mode?
              (let* ((ffs (if (pair? units)
                            (map (lambda (u)
                                   (or (load-interface-funflow u)
                                       (error "Interface does not mount declarative funflow:" u)))
                                 units)
                            (filter (lambda (ff) ((.ref ff 'matches-paths?) changed-files))
                                    (discover-interface-funflows))))
                     (seen (make-hash-table-eq))
                     (out '()))
                (for-each
                 (lambda (ff)
                   (for-each
                    (lambda (t)
                      (let ((tid (.ref t 'id)))
                        (unless (hash-key? seen tid)
                          (hash-put! seen tid #t)
                          (set! out (cons t out)))))
                    (expand-interface-funflow-tasks
                      ff quint-exe q-ver (.ref cfg 'q-steps) (.ref cfg 'q-samples) q-tmo
                      lean-exe l-ver l-tmo cbmc-exe c-ver c-tmo sha-cache sha-mu)))
                 ffs)
                (reverse out))
              (let ((q-tasks (if want-q?
                               (discover-quint-tasks quint-exe q-ver (.ref cfg 'q-steps) (.ref cfg 'q-samples) q-tmo sha-cache sha-mu)
                               '()))
                    (l-tasks (if want-l?
                               (discover-lean-tasks lean-exe l-ver l-tmo sha-cache sha-mu)
                               '()))
                    (c-tasks (if (and want-c? cbmc-exe)
                               (discover-cbmc-tasks cbmc-exe c-ver c-tmo sha-cache sha-mu)
                               '())))
                (append q-tasks l-tasks c-tasks))))
           (_ (when (and (pair? changed-files) (null? all-tasks0))
                (displayln "FORMAL_UNIT_NONE (no interface-mounted FunFlow units matched changed paths)")
                (exit 0)))
           (all-tasks (if f-sub
                        (filter (lambda (t) (str-index-of (symbol->string (.ref t 'id)) f-sub)) all-tasks0)
                        all-tasks0))
           (_ (when (and f-sub (null? all-tasks))
                (error "No formal verification nodes matched --filter" f-sub scope)))
           (strategy (.o (:: @ ParallelFrontierStrategy.)
                         name: 'kontinuum-formal-smp-frontier
                         max-concurrency: workers))
           (nodes (map (lambda (t) (.ref t 'node)) all-tasks))
           (dag (funflow-dag-build nodes strategy: strategy)))
      (unless (.ref dag 'valid?)
        (error "FunFlow formal verification DAG invalid"
               (.ref dag 'duplicate-nodes) (.ref dag 'cycle-nodes) (.ref dag 'unresolved-edges)))
      (let* ((task-map (make-hash-table-eq))
             (fp-table (.ref dag 'fingerprint-table))
             (completed-cas (make-hash-table-eq)))
        (for-each
         (lambda (t)
           (let* ((id (.ref t 'id))
                  (fp (hash-ref fp-table id)))
             (hash-put! task-map id t)
             (when (and (not no-cache?) (cas-disk-hit? cas-dir id fp))
               (hash-put! completed-cas id fp))))
         all-tasks)
        (let* ((resume (funflow-resume-plan dag completed-cas-table: completed-cas strategy: strategy))
               (skipped-ids (.ref resume 'skipped-nodes))
               (ready-ids (append (.ref resume 'ready-frontier) (.ref resume 'deferred-frontier))))
          (displayln "[funflow-formal] scope=" scope
                     " nodes=" (length all-tasks)
                     " cas_hits=" (length skipped-ids)
                     " to_run=" (length ready-ids)
                     " workers=" workers
                     " vm_procs=" (vm-procs)
                     " timeouts=(q:" q-tmo "s l:" l-tmo "s c:" c-tmo "s)"
                     (if no-cache? " mode=cold" " mode=cas"))
          (when (.ref cfg 'list-only?)
            (for-each (lambda (id)
                        (displayln "  " (if (memq id skipped-ids) "[CAS] " "[RUN] ") id))
                      (.ref dag 'topological-order))
            (exit 0))
          (let* ((exec-res (if (pair? ready-ids)
                             (execute-frontier-smp! ready-ids task-map fp-table strategy cas-dir workers)
                             (make-hash-table-eq)))
                 (wall-ms (- (now-ms) t-start))
                 (all-recs '())
                 (failed '())
                 (timed-out '())
                 (q-specs 0) (q-advs 0) (q-sims 0) (q-hits 0) (q-ran 0)
                 (l-suites 0) (l-hits 0) (l-ran 0)
                 (c-harnesses 0) (c-mutants 0) (c-hits 0) (c-ran 0))
            (for-each
             (lambda (t)
               (let* ((id (.ref t 'id))
                      (fam (.ref t 'family))
                      (role (.ref t 'role))
                      (fp (hash-ref fp-table id))
                      (hit? (and (memq id skipped-ids) #t))
                      (rec (if hit?
                             `((id . ,id) (family . ,fam) (role . ,role) (status . ok)
                               (cas-hit . #t) (rc . ,(.ref t 'expected-rc))
                               (expected-rc . ,(.ref t 'expected-rc))
                               (elapsed-ms . 0) (timeout-s . ,(.ref t 'timeout-s))
                               (fingerprint . ,fp))
                             (car (hash-ref exec-res id))))
                      (st (cdr (assq 'status rec))))
                 (set! all-recs (cons rec all-recs))
                 (cond
                  ((eq? st 'timeout) (set! timed-out (cons rec timed-out)))
                  ((not (eq? st 'ok)) (set! failed (cons rec failed)))
                  (else
                   (case fam
                     ((quint)
                      (if hit? (set! q-hits (+ q-hits 1)) (set! q-ran (+ q-ran 1)))
                      (case role
                        ((sim) (set! q-specs (+ q-specs 1)) (set! q-sims (+ q-sims 1)))
                        ((adv) (set! q-advs (+ q-advs 1)))
                        ((standalone-adv) (set! q-advs (+ q-advs 1)))
                        ((standalone-adv-sim) (set! q-advs (+ q-advs 1)) (set! q-sims (+ q-sims 1)))))
                     ((lean)
                      (set! l-suites (+ l-suites 1))
                      (if hit? (set! l-hits (+ l-hits 1)) (set! l-ran (+ l-ran 1))))
                     ((cbmc)
                      (if hit? (set! c-hits (+ c-hits 1)) (set! c-ran (+ c-ran 1)))
                      (if (eq? role 'baseline)
                        (set! c-harnesses (+ c-harnesses 1))
                        (set! c-mutants (+ c-mutants 1)))))))))
             all-tasks)
            (let* ((ran-recs (filter (lambda (r) (not (cdr (assq 'cas-hit r)))) all-recs))
                   (slowest (let take ((k 5)
                                       (xs (list-sort (lambda (a b)
                                                        (> (cdr (assq 'elapsed-ms a))
                                                           (cdr (assq 'elapsed-ms b))))
                                                      ran-recs))
                                       (acc '()))
                              (if (or (= k 0) (null? xs)) (reverse acc)
                                  (take (- k 1) (cdr xs) (cons (car xs) acc)))))
                   (receipt `((schema . kontinuum.formal.funflow-receipt.v1)
                              (scope . ,scope)
                              (filter . ,f-sub)
                              (workers . ,workers)
                              (vm-procs . ,(vm-procs))
                              (dag-digest . ,(.ref dag 'dag-digest))
                              (wall-ms . ,wall-ms)
                              (total-nodes . ,(length all-tasks))
                              (cas-hits . ,(length skipped-ids))
                              (executed . ,(length ready-ids))
                              (failed . ,(length failed))
                              (timed-out . ,(length timed-out))
                              (slowest . ,(map (lambda (r)
                                                 (list (cdr (assq 'id r))
                                                       (cdr (assq 'elapsed-ms r))
                                                       (cdr (assq 'status r))))
                                               slowest))
                              (nodes . ,(reverse all-recs)))))
              (atomic-write-sexp! (string-append cas-dir "/last-receipt.ss") receipt (now-ms))
              (when (pair? slowest)
                (displayln "[funflow-formal] slowest: "
                           (str-join ", "
                                     (map (lambda (r)
                                            (string-append (symbol->string (cdr (assq 'id r)))
                                                           "=" (fmt-sec (cdr (assq 'elapsed-ms r))) "s"))
                                          slowest))))
              (when (or (pair? failed) (pair? timed-out))
                (displayln "FORMAL_FUNFLOW_VERIFY_FAILED (failed=" (length failed)
                           " timed_out=" (length timed-out)
                           " wall_s=" (fmt-sec wall-ms)
                           " receipt=" cas-dir "/last-receipt.ss)")
                (exit 1))
              (when want-q?
                (displayln "QUINT_VERIFY_ALL_OK (specs=" q-specs " adversarial=" q-advs
                           " sims=" q-sims " cas_hits=" q-hits " ran=" q-ran ")"))
              (when want-l?
                (displayln "LEAN_VERIFY_ALL_OK (suites=" l-suites " warning_as_error=true"
                           " cas_hits=" l-hits " ran=" l-ran ")"))
              (when want-c?
                (if (not cbmc-exe)
                  (displayln "CBMC_SKIPPED (cbmc binary not installed on host)")
                  (displayln "CBMC_VERIFY_ALL_OK (harnesses=" c-harnesses
                             " negative_mutants_caught=" c-mutants
                             " cas_hits=" c-hits " ran=" c-ran ")")))
              (displayln "FORMAL_FUNFLOW_VERIFY_ALL_OK (nodes=" (length all-tasks)
                         " cas_hits=" (length skipped-ids)
                         " ran=" (length ready-ids)
                         " workers=" workers
                         " wall_s=" (fmt-sec wall-ms)
                         " dag_digest=" (.ref dag 'dag-digest) ")"))))))))
