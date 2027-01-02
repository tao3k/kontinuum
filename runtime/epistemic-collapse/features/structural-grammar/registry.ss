;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   GrammarCatalogRegistry (`(decode +structural-grammar)`)
;;;
;;; Single-authority runtime registry, bounded compilation sandbox, two-hit /
;;; amortized ROI gate, two-stage promotion firewall (`'r1-soft-shadow ->
;;; 'r1-hard-certified`), and wait-free turn-pinned immutable snapshot store for
;;; `gerbil-parser` LR(1) grammars governed by `GrammarCatalogConfigDomain.`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO serving-layer imports, ZERO `Any`,
;;; ZERO raw mutex locks.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :clan/poo/object
        (only-in :gerbil-parser/src/compiler/parser-ir compile-parser)
        (only-in :gerbil-parser/src/runtime/lr-parser
                 lr-prepare
                 lr-parse/prepared
                 lr-initial-checkpoint
                 lr-checkpoint?
                 lr-checkpoint-state
                 lr-checkpoint-lexical-mode
                 lr-lexical-mode-terminals
                 lr-checkpoint-feed)
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/machine
                 parser-machine?
                 parser-machine-runtime
                 parser-machine-grammar-digest
                 parser-machine-ir)
        (only-in :gerbil-parser/src/runtime/token token-kind token-lexeme)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/active-snapshot
        "packs.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  ;; Built-in compiled `gerbil-parser` language packs
  json-object-grammar
  json-object-parser
  tool-call-json-grammar
  tool-call-json-parser
  plan-dsl-grammar
  plan-dsl-parser
  sexpr-code-grammar
  sexpr-code-parser
  thought-graph-ast-grammar
  thought-graph-ast-parser
  ;; Core structs
  (struct-out lr-state-expectation)
  (struct-out compiled-grammar-entry)
  (struct-out grammar-compile-outcome)
  (struct-out grammar-turn-snapshot)
  (struct-out grammar-catalog-registry)
  ;; Registry lifecycle & sandbox compilation
  create-grammar-catalog-registry
  default-grammar-catalog-registry
  reset-grammar-catalog-registry!
  grammar-registry-current-epoch
  grammar-registry-lookup
  grammar-registry-list-ids
  grammar-registry-stats
  compile-grammar-ir-sandboxed
  ;; Two-hit / amortized ROI gate & two-stage promotion firewall
  grammar-synthesis-roi-admissible?
  record-grammar-format-observation!
  register-synthesized-grammar!
  register-operator-grammar!
  promote-grammar-to-r1-hard!
  ;; Wait-free turn-pinned immutable snapshot & O(1) state expectation lookup
  pin-turn-grammar-snapshot
  grammar-snapshot-state-expectation
  lex-source-with-grammar-entry
  parse-source-accepted-by-entry?
  ;; Telemetry & POO descriptor
  default-grammar-catalog-telemetry-sink
  grammar-catalog-telemetry-snapshot
  reset-grammar-catalog-telemetry!
  GrammarCatalogRegistry. structural-grammar-registry-fault-count reset-structural-grammar-registry-fault-count!)
(def *structural-grammar-registry-fault-count* (make-atomic-fxbox 0)) (def (structural-grammar-registry-fault-count) => :fixnum (atomic-fxbox-ref *structural-grammar-registry-fault-count* (memory-order acquire))) (def (reset-structural-grammar-registry-fault-count!) => :void (atomic-fxbox-set! *structural-grammar-registry-fault-count* 0 (memory-order release)) (void)) (def (%structural-grammar-registry-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *structural-grammar-registry-fault-count* 1 (memory-order relaxed)) #f)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink
;; ============================================================================

;; Slots:
;;   0=sandbox-compile-ok      1=sandbox-compile-reject
;;   2=roi-gate-rejects        3=shadow-registrations
;;   4=hard-promotions         5=hard-promotion-rejects
;;   6=turn-snapshot-pins      7=registry-epoch-flips
(def default-grammar-catalog-telemetry-sink
  (make-still-telemetry-sink
    8
    '(grammar-sandbox-compile-ok
      grammar-sandbox-compile-reject
      grammar-roi-gate-rejects
      grammar-shadow-registrations
      grammar-hard-promotions
      grammar-hard-promotion-rejects
      grammar-turn-snapshot-pins
      grammar-registry-epoch-flips)))

(def (%gc-rec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-grammar-catalog-telemetry-sink slot delta)
  (void))

(def (grammar-catalog-telemetry-snapshot) => :list
  (let ((rd (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_c sum _m _l)
                            (telemetry-sink-read-slot default-grammar-catalog-telemetry-sink i)))
                (:- sum :fixnum)))))
    `((sandbox-compile-ok     . ,(rd 0))
      (sandbox-compile-reject . ,(rd 1))
      (roi-gate-rejects       . ,(rd 2))
      (shadow-registrations   . ,(rd 3))
      (hard-promotions        . ,(rd 4))
      (hard-promotion-rejects . ,(rd 5))
      (turn-snapshot-pins     . ,(rd 6))
      (registry-epoch-flips   . ,(rd 7)))))

(def (reset-grammar-catalog-telemetry!) => :void
  (telemetry-sink-reset! default-grammar-catalog-telemetry-sink)
  (void))

;; ============================================================================
;; 3. Core Data Structures & O(1) LR State Expectation Index
;; ============================================================================

(defstruct lr-state-expectation
  ((state-id        : :fixnum)
   (literals        : :list)
   (token-kinds     : :list)
   (allows-eof?     : :boolean)
   (forced-literal  : :t))
  final: #t)

(defstruct compiled-grammar-entry
  ((grammar-id             : :symbol)
   (grammar-digest         : :string)
   (parser-ir              : :t)
   (lr-runtime             : :t)
   (parser-machine-opt     : :t)
   (state-count            : :fixnum)
   (production-count       : :fixnum)
   (compile-us             : :fixnum)
   (promotion-stage        : :symbol)  ;; 'r1-soft-shadow | 'r1-hard-certified
   (source-layer           : :symbol)  ;; 'base-profile | 'domain-json | 'user-scheme | 'evolution
   (spec-complete?         : :boolean)
   (contract-signed?       : :boolean)
   (contract-signature     : :string)
   (state-expectations-vec : :vector))
  final: #t)

(defstruct grammar-compile-outcome
  ((admitted?        : :boolean)
   (reason           : :symbol)
   (entry-opt        : :t)
   (state-count      : :fixnum)
   (production-count : :fixnum)
   (compile-us       : :fixnum))
  final: #t)

(defstruct grammar-turn-snapshot
  ((grammar-id       : :symbol)
   (grammar-digest   : :string)
   (entry            : compiled-grammar-entry)
   (promotion-stage  : :symbol)
   (registry-epoch   : :fixnum)
   (policy-epoch     : :fixnum))
  final: #t)

(defstruct grammar-catalog-registry
  ((mu             : :t)
   (entries-ab     : :t)
   (epoch-af       : :t)
   (format-hits    : :t))
  final: #t)

(def (%now-us) => :fixnum
  (:- (inexact->exact (truncate (fl* (host-clock-now-s) 1000000.0))) :fixnum))

(def (%symbol-or-string->string x) => :string
  (cond
    ((string? x) x)
    ((symbol? x) (symbol->string x))
    (else "")))

(def (%parse-action-row-expectation (state-id : :fixnum) row) => lr-state-expectation
  (let ((lits '())
        (kinds '())
        (eof? #f))
    (when (list? row)
      (for-each
        (lambda (item)
          (when (pair? item)
            (let ((term (car item)))
              (cond
                ((and (pair? term) (eq? (car term) 'terminal) (pair? (cdr term)))
                 (let ((tag (cadr term)))
                   (cond
                     ((eq? tag 'eof) (set! eof? #t))
                     ((and (eq? tag 'literal) (pair? (cddr term)))
                      (let ((s (%symbol-or-string->string (caddr term))))
                        (when (and (fx> (string-length s) 0) (not (member s lits)))
                          (set! lits (cons s lits)))))
                     ((and (eq? tag 'token) (pair? (cddr term)) (symbol? (caddr term)))
                      (let ((k (caddr term)))
                        (unless (memq k kinds)
                          (set! kinds (cons k kinds))))))))))))
        row))
    (let* ((lits-ord  (reverse lits))
           (kinds-ord (reverse kinds))
           (forced    (if (and (fx= (length lits-ord) 1)
                               (null? kinds-ord)
                               (not eof?))
                        (car lits-ord)
                        #f)))
      (make-lr-state-expectation state-id lits-ord kinds-ord eof? forced))))

(def (%build-state-expectations-vec parser-ir) => :vector
  (let* ((lr-sp   (let ((p (assq 'lr-spec parser-ir))) (and p (cdr p))))
         (actions (and (list? lr-sp) (let ((p (assq 'actions lr-sp))) (and p (cdr p))))))
    (if (vector? actions)
      (let* ((n   (vector-length actions))
             (out (make-vector n #f)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (vector-set! out i (%parse-action-row-expectation i (vector-ref actions i))))
        out)
      (vector))))

(def (grammar-snapshot-state-expectation (snap : grammar-turn-snapshot) (state-id : :fixnum))
  (let ((v (compiled-grammar-entry-state-expectations-vec (grammar-turn-snapshot-entry snap))))
    (if (and (fx>= state-id 0) (fx< state-id (vector-length v)))
      (vector-ref v state-id)
      #f)))

;; ============================================================================
;; 4. Dynamic Lexer & Corpus Verifier for Compiled Grammar Entries
;; ============================================================================

(def (%extract-ir-punct-literals parser-ir) => :list
  (let* ((lrules (let ((p (assq 'lexical-rules parser-ir))) (and p (cdr p))))
         (acc    '()))
    (when (list? lrules)
      (for-each
        (lambda (r)
          (when (and (pair? r) (pair? (cdr r)))
            (let ((expr (cadr r)))
              (when (and (pair? expr) (eq? (car expr) 'literals))
                (for-each
                  (lambda (lit)
                    (when (string? lit)
                      (set! acc (cons (cons (car r) lit) acc))))
                  (cdr expr))))))
        lrules))
    (reverse acc)))

(def (%extract-ir-token-kind-by-pattern parser-ir pat-sym fallback-sym) => :symbol
  (let ((lrules (let ((p (assq 'lexical-rules parser-ir))) (and p (cdr p)))))
    (:- (or (and (list? lrules)
                 (let lp ((rs lrules))
                   (cond
                     ((null? rs) #f)
                     ((and (pair? (car rs))
                           (pair? (cdar rs))
                           (pair? (cadar rs))
                           (eq? (caadar rs) pat-sym))
                      (caar rs))
                     (else (lp (cdr rs))))))
            fallback-sym)
        :symbol)))

(def (%lex-source-dynamic-ir parser-ir (source : :string)) => :list
  (let* ((n         (string-length source))
         (num-kind  (%extract-ir-token-kind-by-pattern parser-ir 'decimal-digit+ 'number))
         (id-kind   (%extract-ir-token-kind-by-pattern parser-ir 'identifier 'identifier))
         (str-kind  (%extract-ir-token-kind-by-pattern parser-ir 'quoted-string 'str))
         (puncts    (%extract-ir-punct-literals parser-ir)))
    (:- (let lp ((i 0 :- :fixnum) (acc '() :- :list))
          (if (fx>= i n)
            (reverse acc)
            (let ((ch (string-ref source i)))
              (cond
                ((char-whitespace? ch)
                 (let scan ((j (fx+ i 1)))
                   (if (and (fx< j n) (char-whitespace? (string-ref source j)))
                     (scan (fx+ j 1))
                     (lp j acc))))
                ((char=? ch #\")
                 (let scan ((j (fx+ i 1)))
                   (cond
                     ((fx>= j n) (lp n (cons (vector str-kind (substring source i n) i n) acc)))
                     ((and (char=? (string-ref source j) #\\) (fx< (fx+ j 1) n))
                      (scan (fx+ j 2)))
                     ((char=? (string-ref source j) #\")
                      (let ((e (fx+ j 1)))
                        (lp e (cons (vector str-kind (substring source i e) i e) acc))))
                     (else (scan (fx+ j 1))))))
                ((and (char>=? ch #\0) (char<=? ch #\9))
                 (let scan ((j (fx+ i 1)))
                   (if (and (fx< j n)
                            (let ((c (string-ref source j)))
                              (and (char>=? c #\0) (char<=? c #\9))))
                     (scan (fx+ j 1))
                     (lp j (cons (vector num-kind (substring source i j) i j) acc)))))
                ((or (char-alphabetic? ch) (char=? ch #\_))
                 (let scan ((j (fx+ i 1)))
                   (if (and (fx< j n)
                            (let ((c (string-ref source j)))
                              (or (char-alphabetic? c) (char-numeric? c)
                                  (char=? c #\_) (char=? c #\-))))
                     (scan (fx+ j 1))
                     (lp j (cons (vector id-kind (substring source i j) i j) acc)))))
                (else
                 (let find-p ((ps puncts))
                   (if (null? ps)
                     (lp (fx+ i 1) (cons (vector 'unknown (substring source i (fx+ i 1)) i (fx+ i 1)) acc))
                     (let* ((p   (car ps))
                            (pk  (car p))
                            (lit (cdr p))
                            (ln  (string-length lit)))
                       (if (and (fx<= (fx+ i ln) n)
                                (string=? (substring source i (fx+ i ln)) lit))
                         (lp (fx+ i ln) (cons (vector pk lit i (fx+ i ln)) acc))
                         (find-p (cdr ps)))))))))))
        :list)))

(def (lex-source-with-grammar-entry (entry : compiled-grammar-entry) (source : :string)) => :list
  (let ((pm (compiled-grammar-entry-parser-machine-opt entry)))
    (if (parser-machine? pm)
      (let* ((raw    (lex-source pm source))
             (extras (let ((p (assq 'extras (compiled-grammar-entry-parser-ir entry))))
                       (cond
                         ((and p (pair? (cdr p)) (list? (cadr p))) (cadr p))
                         ((and p (list? (cdr p))) (cdr p))
                         (else '(whitespace))))))
        (filter (lambda (t) (not (memq (token-kind t) extras))) raw))
      (%lex-source-dynamic-ir (compiled-grammar-entry-parser-ir entry) source))))

(def (parse-source-accepted-by-entry? (entry : compiled-grammar-entry) (source : :string)) => :boolean
  (:- (with-catch
        %structural-grammar-registry-record-fault-false!
        (lambda ()
          (let* ((toks (lex-source-with-grammar-entry entry source))
                 (rt   (compiled-grammar-entry-lr-runtime entry)))
            (if (null? toks)
              #f
              (let ((res (lr-parse/prepared rt toks)))
                (if res #t #f))))))
      :boolean))

;; ============================================================================
;; 5. Bounded Off-Hot-Path Compilation Sandbox
;; ============================================================================

(def (%build-builtin-entry (gid : :symbol) pm (stage : :symbol := 'r1-hard-certified)) => compiled-grammar-entry
  (let* ((ir    (parser-machine-ir pm))
         (rt    (parser-machine-runtime pm))
         (dig   (parser-machine-grammar-digest pm))
         (lr-sp (cdr (assq 'lr-spec ir)))
         (sc    (cdr (assq 'state-count lr-sp)))
         (pc    (length (cdr (assq 'productions lr-sp))))
         (svec  (%build-state-expectations-vec ir)))
    (make-compiled-grammar-entry
      gid dig ir rt pm sc pc 0 stage 'base-profile
      (eq? stage 'r1-hard-certified) #f "" svec)))

(def (compile-grammar-ir-sandboxed (gid : :symbol)
                                   grammar-ir
                                   (source-layer : :symbol := 'evolution)
                                   (max-lr-states : :fixnum := (active-grammar-max-lr-states 4096))
                                   (max-productions : :fixnum := (active-grammar-max-productions 1024))
                                   (max-compile-ms : :fixnum := (active-grammar-max-compile-ms 50)))
  => grammar-compile-outcome
  (let ((t0 (%now-us)))
    (:- (with-catch
          (lambda (_e)
            (let ((elapsed-us (fxmax 0 (fx- (%now-us) t0))))
              (%gc-rec! 1 1)
              (make-grammar-compile-outcome #f 'compile-error #f 0 0 elapsed-us)))
          (lambda ()
            (let* ((ir         (compile-parser grammar-ir))
                   (lr-sp      (cdr (assq 'lr-spec ir)))
                   (sc         (:- (cdr (assq 'state-count lr-sp)) :fixnum))
                   (pc         (:- (length (cdr (assq 'productions lr-sp))) :fixnum))
                   (elapsed-us (fxmax 0 (fx- (%now-us) t0)))
                   (elapsed-ms (fxquotient elapsed-us 1000)))
              (cond
                ((fx> sc max-lr-states)
                 (%gc-rec! 1 1)
                 (make-grammar-compile-outcome #f 'state-limit-exceeded #f sc pc elapsed-us))
                ((fx> pc max-productions)
                 (%gc-rec! 1 1)
                 (make-grammar-compile-outcome #f 'production-limit-exceeded #f sc pc elapsed-us))
                ((fx> elapsed-ms max-compile-ms)
                 (%gc-rec! 1 1)
                 (make-grammar-compile-outcome #f 'compile-timeout #f sc pc elapsed-us))
                (else
                 (let* ((rt    (lr-prepare lr-sp))
                        (dig   (string-append "sha256:" (sha256-text (object->string ir))))
                        (svec  (%build-state-expectations-vec ir))
                        (entry (make-compiled-grammar-entry
                                 gid dig ir rt #f sc pc elapsed-us
                                 'r1-soft-shadow source-layer #f #f "" svec)))
                   (%gc-rec! 0 1)
                   (make-grammar-compile-outcome #t 'ok entry sc pc elapsed-us)))))))
        grammar-compile-outcome)))

;; ============================================================================
;; 6. Registry Lifecycle, Two-Hit ROI Gate & Two-Stage Promotion Firewall
;; ============================================================================

(def (%make-initial-entries-table)
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'json-object    (%build-builtin-entry 'json-object    json-object-parser    'r1-hard-certified))
    (hash-put! ht 'tool-call-json (%build-builtin-entry 'tool-call-json tool-call-json-parser 'r1-hard-certified))
    (hash-put! ht 'plan-dsl          (%build-builtin-entry 'plan-dsl          plan-dsl-parser          'r1-hard-certified))
    (hash-put! ht 'sexpr-code        (%build-builtin-entry 'sexpr-code        sexpr-code-parser        'r1-soft-shadow))
    (hash-put! ht 'thought-graph-ast (%build-builtin-entry 'thought-graph-ast thought-graph-ast-parser 'r1-hard-certified))
    ht))

(def (%clone-hash-table-eq src)
  (let ((dst (make-hash-table-eq)))
    (hash-for-each (lambda (k v) (hash-put! dst k v)) src)
    dst))

(def (create-grammar-catalog-registry) => grammar-catalog-registry
  (make-grammar-catalog-registry
    (make-completion-fifo-gate 'grammar-catalog-registry)
    (make-atomic-box (%make-initial-entries-table))
    (make-atomic-fxbox 1)
    (make-hash-table)))

(def default-grammar-catalog-registry (create-grammar-catalog-registry))

(def (reset-grammar-catalog-registry!
       (reg : grammar-catalog-registry := default-grammar-catalog-registry)) => :void
  (using (r reg :- grammar-catalog-registry)
    (with-completion-fifo-gate r.mu
      (atomic-box-set! r.entries-ab (%make-initial-entries-table) (memory-order release))
      (atomic-fxbox-set! r.epoch-af 1 (memory-order release))
      (hash-clear! r.format-hits)))
  (void))

(def (grammar-registry-current-epoch
       (reg : grammar-catalog-registry := default-grammar-catalog-registry)) => :fixnum
  (atomic-fxbox-ref (grammar-catalog-registry-epoch-af reg) (memory-order acquire)))

(def (grammar-registry-lookup (gid : :symbol)
                              (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let ((tbl (atomic-box-ref (grammar-catalog-registry-entries-ab reg) (memory-order acquire))))
    (hash-get tbl gid)))

(def (grammar-registry-list-ids
       (reg : grammar-catalog-registry := default-grammar-catalog-registry)) => :list
  (let ((tbl (atomic-box-ref (grammar-catalog-registry-entries-ab reg) (memory-order acquire))))
    (:- (hash-keys tbl) :list)))

(def (grammar-registry-stats
       (reg : grammar-catalog-registry := default-grammar-catalog-registry)) => :list
  (let* ((tbl   (atomic-box-ref (grammar-catalog-registry-entries-ab reg) (memory-order acquire)))
         (epoch (grammar-registry-current-epoch reg))
         (hard  0)
         (soft  0))
    (hash-for-each
      (lambda (_k v)
        (if (eq? (compiled-grammar-entry-promotion-stage (:- v compiled-grammar-entry)) 'r1-hard-certified)
          (set! hard (fx+ hard 1))
          (set! soft (fx+ soft 1))))
      tbl)
    `((epoch . ,epoch)
      (total . ,(hash-length tbl))
      (r1-hard-certified . ,hard)
      (r1-soft-shadow . ,soft))))

(def (grammar-synthesis-roi-admissible? (seen-count : :fixnum)
                                        (expected-saved-tokens : :fixnum)
                                        (synthesis-cost-tokens : :fixnum)
                                        (min-seen : :fixnum := (active-grammar-min-seen-for-auto-synthesis 2)))
  => :boolean
  (and (fx>= seen-count (fxmax 2 min-seen))
       (fx> (fx* seen-count expected-saved-tokens) synthesis-cost-tokens)))

(def (record-grammar-format-observation! (fingerprint : :string)
                                         (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  => :fixnum
  (using (r reg :- grammar-catalog-registry)
    (:- (with-completion-fifo-gate r.mu
          (let* ((prev (or (hash-get r.format-hits fingerprint) 0))
                 (next (fx+ prev 1)))
            (hash-put! r.format-hits fingerprint next)
            next))
        :fixnum)))

(def (%publish-entry-immutable! (reg : grammar-catalog-registry) (entry : compiled-grammar-entry)) => :fixnum
  (using (r reg :- grammar-catalog-registry)
    (:- (with-completion-fifo-gate r.mu
          (let* ((old-tbl (atomic-box-ref r.entries-ab (memory-order acquire)))
                 (new-tbl (%clone-hash-table-eq old-tbl)))
            (hash-put! new-tbl (compiled-grammar-entry-grammar-id entry) entry)
            (atomic-box-set! r.entries-ab new-tbl (memory-order release))
            (let ((next-ep (fx+ (atomic-fxbox-fetch-add! r.epoch-af 1 (memory-order acquire-release)) 1)))
              (%gc-rec! 7 1)
              next-ep)))
        :fixnum)))

(def (register-synthesized-grammar! (gid : :symbol)
                                    (format-fingerprint : :string)
                                    grammar-ir
                                    (expected-saved-tokens : :fixnum := 64)
                                    (synthesis-cost-tokens : :fixnum := 96)
                                    (reg : grammar-catalog-registry := default-grammar-catalog-registry)
                                    (max-lr-states : :fixnum := (active-grammar-max-lr-states 4096))
                                    (max-productions : :fixnum := (active-grammar-max-productions 1024))
                                    (max-compile-ms : :fixnum := (active-grammar-max-compile-ms 50))
                                    (min-seen : :fixnum := (active-grammar-min-seen-for-auto-synthesis 2)))
  (if (not (active-grammar-meta-synthesis-enabled? #t))
    (values #f 'synthesis-disabled #f)
    (let ((seen (using (r reg :- grammar-catalog-registry)
                  (:- (with-completion-fifo-gate r.mu
                        (or (hash-get r.format-hits format-fingerprint) 0))
                      :fixnum))))
      (if (not (grammar-synthesis-roi-admissible? seen expected-saved-tokens synthesis-cost-tokens min-seen))
        (begin
          (%gc-rec! 2 1)
          (values #f 'roi-gate-rejected #f))
        (let ((out (compile-grammar-ir-sandboxed gid grammar-ir 'evolution
                                                 max-lr-states max-productions max-compile-ms)))
          (if (not (grammar-compile-outcome-admitted? out))
            (values #f (grammar-compile-outcome-reason out) out)
            (let ((entry (:- (grammar-compile-outcome-entry-opt out) compiled-grammar-entry)))
              (%publish-entry-immutable! reg entry)
              (%gc-rec! 3 1)
              (values #t 'registered-r1-soft-shadow entry))))))))

(def (register-operator-grammar! (gid : :symbol)
                                 grammar-ir
                                 (source-layer : :symbol := 'domain-json)
                                 (reg : grammar-catalog-registry := default-grammar-catalog-registry)
                                 (max-lr-states : :fixnum := (active-grammar-max-lr-states 4096))
                                 (max-productions : :fixnum := (active-grammar-max-productions 1024))
                                 (max-compile-ms : :fixnum := (active-grammar-max-compile-ms 50)))
  (let ((out (compile-grammar-ir-sandboxed gid grammar-ir source-layer
                                           max-lr-states max-productions max-compile-ms)))
    (if (not (grammar-compile-outcome-admitted? out))
      (values #f (grammar-compile-outcome-reason out) out)
      (let ((entry (:- (grammar-compile-outcome-entry-opt out) compiled-grammar-entry)))
        (%publish-entry-immutable! reg entry)
        (%gc-rec! 3 1)
        (values #t 'registered-r1-soft-shadow entry)))))

(def (promote-grammar-to-r1-hard! (gid : :symbol)
                                  (corpus-samples : :list := '())
                                  (contract-signature : :string := "")
                                  (signer-key : :string := "")
                                  (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let ((entry-opt (grammar-registry-lookup gid reg)))
    (if (not (compiled-grammar-entry? entry-opt))
      (begin
        (%gc-rec! 5 1)
        (values #f 'unknown-grammar #f))
      (let* ((e          (:- entry-opt compiled-grammar-entry))
             (dig        (compiled-grammar-entry-grammar-digest e))
             (corpus-ok? (and (pair? corpus-samples)
                              (let lp ((xs corpus-samples))
                                (cond
                                  ((null? xs) #t)
                                  ((and (string? (car xs))
                                        (parse-source-accepted-by-entry? e (car xs)))
                                   (lp (cdr xs)))
                                  (else #f)))))
             (sig-ok?    (and (fx> (string-length contract-signature) 8)
                              (fx> (string-length signer-key) 0)
                              (string=? contract-signature
                                        (string-append "sig:" (sha256-text (string-append dig ":" signer-key)))))))
        (if (or corpus-ok? sig-ok?)
          (let ((promoted (make-compiled-grammar-entry
                            (compiled-grammar-entry-grammar-id e)
                            dig
                            (compiled-grammar-entry-parser-ir e)
                            (compiled-grammar-entry-lr-runtime e)
                            (compiled-grammar-entry-parser-machine-opt e)
                            (compiled-grammar-entry-state-count e)
                            (compiled-grammar-entry-production-count e)
                            (compiled-grammar-entry-compile-us e)
                            'r1-hard-certified
                            (compiled-grammar-entry-source-layer e)
                            corpus-ok?
                            sig-ok?
                            (if sig-ok? contract-signature "")
                            (compiled-grammar-entry-state-expectations-vec e))))
            (%publish-entry-immutable! reg promoted)
            (%gc-rec! 4 1)
            (values #t 'promoted-r1-hard promoted))
          (begin
            (%gc-rec! 5 1)
            (values #f 'promotion-firewall-rejected e)))))))

;; ============================================================================
;; 7. Wait-Free Turn-Pinned Immutable Snapshot Acquire
;; ============================================================================

(def (pin-turn-grammar-snapshot (gid : :symbol)
                                (policy-epoch : :fixnum := 0)
                                (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let* ((epoch (grammar-registry-current-epoch reg))
         (tbl   (atomic-box-ref (grammar-catalog-registry-entries-ab reg) (memory-order acquire)))
         (hit   (hash-get tbl gid)))
    (if (compiled-grammar-entry? hit)
      (let ((e (:- hit compiled-grammar-entry)))
        (%gc-rec! 6 1)
        (make-grammar-turn-snapshot
          (compiled-grammar-entry-grammar-id e)
          (compiled-grammar-entry-grammar-digest e)
          e
          (compiled-grammar-entry-promotion-stage e)
          epoch
          policy-epoch))
      #f)))

;; ============================================================================
;; 8. POO Prototype Descriptor
;; ============================================================================

(.def GrammarCatalogRegistry.
  namespace:           'Runtime.Decode.Features.StructuralGrammar
  feature:             'structural-grammar
  config-domain:       'grammars
  bounded-sandbox?:    #t
  two-stage-firewall?: #t
  turn-pinned?:        #t
  default-registry:    default-grammar-catalog-registry
  telemetry-sink:      default-grammar-catalog-telemetry-sink)
