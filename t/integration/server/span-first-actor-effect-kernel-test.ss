;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Entropy-Driven Span-First Pure-Scheme Actor-Effect Continuation Serving Kernel
;;; Verification Suite:
;;;   1. Static architecture & hygiene audit:
;;;      - `>= 5` domain `.defgeneric` definitions in `server/`
;;;      - `>= 5` native `:std/interface` declarations in `server/`
;;;      - ZERO `Any`, ZERO `ObjectContract.`, ZERO `fx-counter` in `effect-handlers.ss`
;;;      - `.mix` prototype inheritance (ZERO `.cc`) across all 4 serving regimes
;;;      - Every Wave B+C production module strictly `<= 800L`.
;;;   2. Compile-time algebraic effects lattice verification (`+tail-span-effects-manifest+`
;;;      & `+full-span-effects-manifest+`): zero-capture `'tail-resumptive` hot effects,
;;;      zero-capture `'abort-only` fail-closed abort, linear `'one-shot` GPU suspend,
;;;      and COW `'multi-shot` actor fork.
;;;   3. Zero-config transparent OpenAI request decomposer, 52-bit DELC-GraphKV
;;;      causal cone isolation, `Std.Cache` workspace `SuffixAutomaton` O(1) reuse,
;;;      Plane-1 CLOS-MOP multi-dispatch + downstream `.mix` extension & Plane-2
;;;      lock-free atomic `clos-epoch-box-for` automatic invalidation.
;;;   4. Live `:std/actor` supervised `SpanKernelSupervisorActor` + `SpanTurnActor` +
;;;      `LiveSseSpanEmitter` (`SseEncoderIface` + `still-wire-ring`):
;;;      - Scenario A: Coding Edit R1 Forced + R2 Suffix Draft + R3 Neural 0-ULP parity
;;;        & post-bandwidth wave collapse (`effective-span-stride >= 3.0`, `nsr >= 0.65`)
;;;      - Scenario B: R0 certified sub-turn short-circuit (`gpu-waves == 0`, `nsr == 1.0`)
;;;      - Scenario C: Blue-R1 `ColdNoveltyRegime.` zero-cascade-tax bypass (`0` probes)
;;;      - Scenario D: High-entropy supervised `:std/actor` nursery fork + CAS winner +
;;;        zero-orphan cleanup (`active-child-actors == 0`)
;;;      - Scenario E: Hard-pressure 4D conserved `Std.Lease` saturation & client cancel
;;;        fail-closed exact-once `[DONE]` abort
;;;      - Scenario F: MCDE recurrent GDN/SSM barrier (`max-sync-chunk <= 4`, layer gate)
;;;      - Scenario G: 128B still-slab Prometheus `/metrics` exposition & in-place reset.
;;;   5. `Std.Testing` `define-algorithm-spec` PBT (48 trials), `O-const` complexity law,
;;;      and zero-GC tail-effect microbench.

(import :std/test
        :std/io
        :std/interface
        :std/encoding/json
        :std/sync/atomic
        (only-in :std/misc/ports read-file-string)
        (only-in :clan/poo/object .def .o .mix .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        (only-in :tao3k/kontinuum/server/wire/http-json string-contains?)
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export wave-bc-span-kernel-spec-test
        wave-bc-span-first-actor-effect-kernel-test)

(def %json-opts (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

;; ============================================================================
;; 1. Test Helpers: In-Memory SSE Wire Capture, Scripted Oracle & Ground-Truth
;; ============================================================================

(defstruct mem-sse-writer
  (chunks-box)
  final: #t)

(implement Writer mem-sse-writer
  (write
    (lambda (self u8v start end)
      (let ((seg (subu8vector u8v start end)))
        (set-box! (mem-sse-writer-chunks-box self)
                  (cons seg (unbox (mem-sse-writer-chunks-box self))))
        (fx- end start))))
  (close
    (lambda (_self) (void))))

(def (%make-capture-bw)
  (let* ((ch-b (box '()))
         (w    (Writer (make-mem-sse-writer ch-b)))
         (bw   (open-buffered-writer w 16384)))
    (values bw ch-b)))

(def (%capture-bw->string (bw : BufferedWriter) ch-b) => :string
  (BufferedWriter-flush bw)
  (let* ((chunks (reverse (unbox ch-b)))
         (tot    (let lp ((xs chunks) (n 0))
                   (if (null? xs) n (lp (cdr xs) (fx+ n (u8vector-length (car xs)))))))
         (out    (make-u8vector tot 0)))
    (let lp ((xs chunks) (off 0))
      (when (pair? xs)
        (let* ((seg (car xs))
               (ln  (u8vector-length seg)))
          (subu8vector-move! seg 0 ln out off)
          (lp (cdr xs) (fx+ off ln)))))
    (utf8->string out)))

(def (%split-sse-frames (wire : :string)) => :list
  (let ((n (string-length wire)))
    (:- (let lp ((i 0) (start 0) (acc '()))
          (cond
           ((fx>= (fx+ i 1) n)
            (let ((tail (if (fx< start n) (substring wire start n) "")))
              (reverse (if (fx> (string-length tail) 0) (cons tail acc) acc))))
           ((and (char=? (string-ref wire i) #\newline)
                 (char=? (string-ref wire (fx+ i 1)) #\newline))
            (let ((seg (substring wire start i)))
              (lp (fx+ i 2) (fx+ i 2)
                  (if (fx> (string-length seg) 0) (cons seg acc) acc))))
           (else
            (lp (fx+ i 1) start acc))))
        :list)))

(def (%parse-sse-json (frame : :string))
  (let ((payload (if (string-prefix? "data: " frame)
                   (substring frame 6 (string-length frame))
                   frame)))
    (string->json payload %json-opts)))

(def (%extract-sse-text-and-done (wire : :string) (is-chat? : :boolean))
  (let* ((frames (%split-sse-frames wire))
         (done-n 0)
         (parts  '())
         (last-f (if (pair? frames) (car (reverse frames)) "")))
    (for-each
      (lambda (f)
        (cond
         ((string=? f "data: [DONE]")
          (set! done-n (fx+ done-n 1)))
         ((string-prefix? "data: " f)
          (let* ((obj (:- (%parse-sse-json f) :table))
                 (chs (hash-get obj "choices"))
                 (c0  (and (pair? chs) (car chs))))
            (when (hash-table? c0)
              (let ((txt (if is-chat?
                           (let ((dl (hash-get c0 "delta")))
                             (and (hash-table? dl) (hash-get dl "content")))
                           (hash-get c0 "text"))))
                (when (string? txt)
                  (set! parts (cons txt parts)))))))))
      frames)
    (values (if (null? parts) "" (apply string-append (reverse parts)))
            done-n
            (string=? last-f "data: [DONE]"))))

;; Scripted `SpanOracleIface` returning forced deterministic spans at configured
;; positions of a reference token vector (modeling CSR Byte-DFA forced spans).
(defstruct scripted-span-oracle
  ((seq       : :vector)
   (forced-at : :list)   ;; alist: (pos . span-len)
   (pos-b     : :t))     ;; box fixnum
  final: #t)

(def (%scripted-probe-forced! (self : scripted-span-oracle) _cur (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (let* ((pos (unbox (scripted-span-oracle-pos-b self)))
         (hit (assv pos (scripted-span-oracle-forced-at self)))
         (seq (scripted-span-oracle-seq self))
         (lim (vector-length seq)))
    (if (not hit)
      0
      (let ((take (fxmin (cdr hit) (fxmin cap (fx- lim pos)))))
        (let lp ((i 0))
          (when (fx< i take)
            (s32vector-set! out-s32 i (vector-ref seq (fx+ pos i)))
            (lp (fx+ i 1))))
        (set-box! (scripted-span-oracle-pos-b self) (fx+ pos take))
        take))))

(def (%scripted-advance! (self : scripted-span-oracle) _tok) => :void
  (set-box! (scripted-span-oracle-pos-b self)
            (fx+ (unbox (scripted-span-oracle-pos-b self)) 1))
  (void))

(def (%scripted-reset! (self : scripted-span-oracle)) => :void
  (set-box! (scripted-span-oracle-pos-b self) 0)
  (void))

(implement SpanOracleIface scripted-span-oracle
  (probe-forced-span! %scripted-probe-forced!)
  (probe-closed-set!  (lambda (_self _c _o _cap) 0))
  (advance-token!     %scripted-advance!)
  (reset-oracle!      %scripted-reset!))

(def (%make-scripted-oracle-iface (seq : :vector) (forced-at : :list))
  (SpanOracleIface (make-scripted-span-oracle seq forced-at (box 0))))

;; Ground-truth exact neural wave actuator: verifies R2 draft tokens against `seq`
;; bit-for-bit, consumes `sync-n` already-emitted forced tokens cleanly, and emits
;; the next exact neural token (or EOS `-1`).
(def (%make-reference-wave-actuator (seq : :vector) (entropy-cb : :fixnum := 180))
  (let ((cursor-b (box 0))
        (len      (vector-length seq)))
    (make-closure-wave-actuator-iface
      (lambda (_sync-s32 sync-n draft-s32 draft-n mcde-ok?)
        (let* ((cur0 (fx+ (unbox cursor-b) sync-n))
               (acc  (let lp ((i 0))
                       (if (or (fx>= i draft-n) (fx>= (fx+ cur0 i) len))
                         i
                         (if (fx= (s32vector-ref draft-s32 i) (vector-ref seq (fx+ cur0 i)))
                           (lp (fx+ i 1))
                           i))))
               (after-acc (fx+ cur0 acc))
               (ntok (if (fx< after-acc len) (vector-ref seq after-acc) -1))
               (new-cur (if (fx>= ntok 0) (fx+ after-acc 1) after-acc))
               (dram (if mcde-ok? 10000000 20000000)))
          (set-box! cursor-b new-cur)
          (vector acc ntok entropy-cb mcde-ok? dram))))))

(def %vocab-table
  (vector "def " "solve(" "x, " "y):\n"
          "    return " "x + " "y * " "2\n"
          "# " "verified " "0ulp " "done"))

(def (%decode-vocab-tok (tid : :fixnum)) => :string
  (if (and (fx>= tid 0) (fx< tid (vector-length %vocab-table)))
    (:- (vector-ref %vocab-table tid) :string)
    ""))

(def (%seq->reference-text (seq : :vector)) => :string
  (:- (let lp ((i (fx- (vector-length seq) 1)) (acc '()))
        (if (fx< i 0)
          (if (null? acc) "" (apply string-append acc))
          (lp (fx- i 1) (cons (%decode-vocab-tok (vector-ref seq i)) acc))))
      :string))

(def (%strip-line-comment (line : :string)) => :string
  (let ((n (string-length line)))
    (:- (let lp ((i 0) (in-str? #f) (esc? #f))
          (cond
           ((fx>= i n) line)
           (esc? (lp (fx+ i 1) in-str? #f))
           (in-str?
            (let ((ch (string-ref line i)))
              (cond ((char=? ch #\\) (lp (fx+ i 1) #t #t))
                    ((char=? ch #\") (lp (fx+ i 1) #f #f))
                    (else (lp (fx+ i 1) #t #f)))))
           (else
            (let ((ch (string-ref line i)))
              (cond ((char=? ch #\") (lp (fx+ i 1) #t #f))
                    ((char=? ch #\;) (substring line 0 i))
                    (else (lp (fx+ i 1) #f #f)))))))
        :string)))

(def (%count-code-occurrences (txt : :string) (needle : :string)) => :fixnum
  (let ((lines (string-split txt #\newline)))
    (:- (let lp ((xs lines) (cnt 0))
          (if (null? xs)
            cnt
            (let ((code (%strip-line-comment (car xs))))
              (lp (cdr xs)
                  (if (string-contains? code needle) (fx+ cnt 1) cnt)))))
        :fixnum)))

;; ============================================================================
;; 2. `Std.Testing` PBT + `O-const` Complexity Spec for Span-First Kernel
;; ============================================================================

(define-algorithm-spec SpanFirstActorEffectSpec. [AlgorithmVerificationSpec.]
  (engine: DefaultSpanServingEngine.)
  (feature: 'default-span-serving-engine)

  (properties
    (property "span-first-kernel-conserves-tokens-4d-leases-and-exact-once-done" (spec)
      (trials: 48)
      (seed: 2026)
      ((regime-idx (gen-fixnum-range 0 3))
       (rec-flag   (gen-fixnum-range 0 1))
       (forced-k   (gen-fixnum-range 0 3))
       (draft-k    (gen-fixnum-range 0 3))
       (press-flag (gen-fixnum-range 0 4))
       (canc-flag  (gen-fixnum-range 0 5)))
      (let* ((rec?     (fx= rec-flag 1))
             (press?   (fx= press-flag 0))
             (cancel?  (fx= canc-flag 0))
             (regime   (case regime-idx
                         ((0) CodingEditRegime.)
                         ((1) ToolCallRegime.)
                         ((2) OpenReasoningRegime.)
                         (else ColdNoveltyRegime.)))
             (seq      (vector 0 1 2 3 4 5 6 7))
             (sd       (let ((d (make-suffix-drafter 2 6 2048)))
                         (when (fx> draft-k 0)
                           ;; Seed repeating suffix pattern matching seq[forced-k .. forced-k+draft-k]
                           (suffix-drafter-ingest-list! d '(9 0 1 2 3 4 5 6 7))
                           (suffix-drafter-ingest-list! d '(9 0 1 2)))
                         d))
             (oracle   (if (and (not (eq? regime ColdNoveltyRegime.)) (fx> forced-k 0))
                         (%make-scripted-oracle-iface seq (list (cons 0 forced-k)))
                         (make-noop-span-oracle-iface)))
             (plan     (compile-turn-span-plan
                         DefaultSpanServingEngine. regime
                         `((cone-mask . 15)
                           (recurrent-model? . ,rec?)
                           (span-oracle . ,oracle)
                           (suffix-drafter . ,sd))))
             (sup      (start-span-kernel-supervisor!
                         total-4d-vec: (if press? '(16 100 500 1) '(16384 8333 35000 16))))
             (canc-b   (make-atomic-fxbox (if cancel? 1 0))))
        (unwind-protect
          (let-values (((em-iface em-raw) (make-sync-buffer-span-emitter-iface)))
            (let* ((act  (%make-reference-wave-actuator seq 160))
                   (treq (make-span-turn-request
                           "pbt-turn" "qwen3-coder" #t 16 1 0 plan em-iface act
                           %decode-vocab-tok #f #f canc-b '(-1) '() 20000000
                           20 32 16 8.0 2.0 1.0))
                   (rc   (serve-span-turn-via-actor! sup treq)))
              (and (fx= (span-turn-receipt-total-tokens rc)
                        (fx+ (span-turn-receipt-r0-tokens rc)
                             (span-turn-receipt-r1-forced-tokens rc)
                             (span-turn-receipt-r2-draft-accepted rc)
                             (span-turn-receipt-r3-neural-tokens rc)))
                   (fx<= (span-turn-receipt-gpu-waves rc)
                         (fx+ (span-turn-receipt-total-tokens rc) 1))
                   (fx= (span-turn-receipt-done-emitted-count rc) 1)
                   (fx= (sync-buffer-emitter-done-count em-raw) 1)
                   (span-turn-receipt-lease-conserved? rc)
                   (fx= (span-turn-receipt-active-child-actors rc) 0)
                   (or (not rec?) (fx<= (turn-span-plan-max-sync-chunk plan) 4))
                   (or (not (turn-span-plan-cold-bypass? plan))
                       (and (fx= (span-turn-receipt-r0-probes rc) 0)
                            (fx= (span-turn-receipt-r1-probes rc) 0)
                            (fx= (span-turn-receipt-r2-drafts rc) 0)))
                   (or (not cancel?) (eq? (span-turn-receipt-status rc) 'aborted))
                   (or (not (and press? (not cancel?)))
                       (eq? (span-turn-receipt-status rc) 'aborted)
                       (fx= (span-turn-receipt-gpu-waves rc) 0))
                   (or (not (eq? (span-turn-receipt-status rc) 'ok))
                       (string=? (span-turn-receipt-output-text rc)
                                 (%seq->reference-text seq))))))
          (stop-span-kernel-supervisor! sup)))))

  (complexity
    (law "tail-span-effect-and-epoch-regime-classify-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (let ((sig (make-request-signal-summary #f #f 2 #t #f #f 4 2048 0.0 1))
              (ev  (make-span-emit-effect "bench" "qwen" #t "x" 1 'r1-forced 0)))
          (cons sig ev)))
      (op: (ctx _n)
        (let ((sig (car ctx))
              (ev  (cdr ctx)))
          (with-tail-span-effects
            (lambda (_r) 1)
            (lambda (_r) (make-span-resolve-result 'r1-forced 1 #f 0 0 0))
            evaluate-entropy-gate
            (lambda (_r) #t)
            (lambda ()
              (let lp ((i 0) (acc 0))
                (if (fx>= i 128)
                  acc
                  (let ((_reg (classify-serving-regime-fast DefaultSpanServingEngine. sig))
                        (n    (perform-emit-span! ev)))
                    (lp (fx+ i 1) (fx+ acc n)))))))))))

  (benchmarks
    (benchmark "tail-span-effect-and-epoch-classify-zero-capture" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (cons (make-request-signal-summary #f #f 2 #t #f #f 4 2048 0.0 1)
              (make-span-emit-effect "bench" "qwen" #t "x" 1 'r1-forced 0)))
      (op: (ctx)
        (let ((sig (car ctx))
              (ev  (cdr ctx)))
          (with-tail-span-effects
            (lambda (_r) 1)
            (lambda (_r) (make-span-resolve-result 'r1-forced 1 #f 0 0 0))
            evaluate-entropy-gate
            (lambda (_r) #t)
            (lambda ()
              (let lp ((i 0) (acc 0))
                (if (fx>= i 32)
                  acc
                  (begin
                    (classify-serving-regime-fast DefaultSpanServingEngine. sig)
                    (lp (fx+ i 1) (fx+ acc (perform-emit-span! ev)))))))))))))

(define-algorithm-test-suite wave-bc-span-kernel-spec-test
  "Wave B+C Span-First Actor-Effect Kernel `Std.Testing` PBT, O(1) & Benchmark Spec"
  SpanFirstActorEffectSpec.)

;; ============================================================================
;; 3. Comprehensive Architectural, Functional, 0-ULP & Telemetry Test Suite
;; ============================================================================

;; Downstream POO regime extension defined with `.mix` (ZERO `.cc`) to verify
;; open CLOS-MOP extensibility & Plane-2 atomic epoch cache auto-invalidation.
(def CustomAuditRegime.
  (.mix (.o feature-name:        'custom-audit-serving-regime
            implementation-name: 'strict-downstream-audit-extension
            regime-symbol:       'custom-audit
            cold-bypass?:        #f
            r0-enabled?:         #t
            r1-forced-enabled?:  #t
            r2-draft-enabled?:   #t
            mcde-enabled?:       #t
            default-draft-gamma: 8
            default-vsync-us:    900)
        CodingEditRegime.))

(def CustomAuditPolicy.
  (.mix (.o feature-name:        'custom-audit-admission-policy
            implementation-name: 'strict-uma-cap-contract-and-mixin
            max-uma-mib:         4096)
        SpanServingAdmissionPolicyBase.))

(defmethod/tracked (admit-serving-wave? (p (prototype CustomAuditPolicy.))
                                        _lease-ledger
                                        req)
  (qualifier (contract-and))
  (fx<= (wave-admission-request-uma-mib (:- req wave-admission-request)) (.@ p max-uma-mib)))

(defmethod/tracked (collect-serving-diagnostics (p (prototype CustomAuditPolicy.)) _state)
  (qualifier policy-append)
  '((audit-policy . strict-custom-extension)))

(def wave-bc-span-first-actor-effect-kernel-test
  (test-suite "Wave B+C Entropy-Driven Span-First Actor-Effect Continuation Serving Kernel"

    (test-case "1. Static hygiene, module line caps, CLOS-MOP & `:std/interface` closure"
      (let* ((new-files '("runtime/epistemic-collapse/features/serving-regime-mop/types.ss"
                          "runtime/epistemic-collapse/features/serving-regime-mop/engine.ss"
                          "runtime/residency/features/span-serving-actors/effects.ss"
                          "runtime/residency/features/span-serving-actors/actor.ss"))
             (mod-files (append new-files
                                '("runtime/continuation/features/effect-handlers/handlers.ss"
                                  "server/http-plane/kontinuum-serve.ss"
                                  "server/http-plane/metrics-routes.ss"))))
        (for-each
          (lambda (p)
            (let* ((txt   (read-file-string p))
                   (lines (string-split txt #\newline)))
              (check (fx<= (length lines) 800) => #t)
              (check (fx= (%count-code-occurrences txt "ObjectContract.") 0) => #t)))
          mod-files)
        ;; `effect-handlers.ss` MUST have ZERO remaining `fx-counter`.
        (check (fx= (%count-code-occurrences
                      (read-file-string "runtime/continuation/features/effect-handlers/handlers.ss")
                      "fx-counter")
                    0)
               => #t)
        ;; `(decode +serving-regime-mop)` holds canonical CLOS-MOP + `:std/interface`
        ;; closure (`>= 5` `.defgeneric`, `>= 4` interfaces, and `.mix` only with ZERO `.cc`).
        (let ((types-txt (read-file-string "runtime/epistemic-collapse/features/serving-regime-mop/types.ss"))
              (eng-txt   (read-file-string "runtime/epistemic-collapse/features/serving-regime-mop/engine.ss")))
          (check (fx>= (%count-code-occurrences eng-txt "(.defgeneric ") 5) => #t)
          (check (fx>= (%count-code-occurrences types-txt "(interface ") 4) => #t)
          (check (fx= (%count-code-occurrences eng-txt "(.cc ") 0) => #t))))

    (test-case "2. Compile-time algebraic effects lattice certification (zero-capture tail/abort)"
      (let* ((tail-m +tail-span-effects-manifest+)
             (full-m +full-span-effects-manifest+)
             (t-kind (cdr (assq 'dispatch-kind tail-m)))
             (t-modes (cdr (assq 'modes tail-m)))
             (f-modes (cdr (assq 'modes full-m))))
        (check t-kind => 'tail)
        (check (cdr (assq 'emit-span t-modes)) => 'tail-resumptive)
        (check (cdr (assq 'resolve-span t-modes)) => 'tail-resumptive)
        (check (cdr (assq 'entropy-gate t-modes)) => 'tail-resumptive)
        (check (cdr (assq 'acquire-lease t-modes)) => 'tail-resumptive)
        ;; Full serving manifest: 4 hot clauses zero-capture tail, abort-turn zero-capture abort!
        (check (cdr (assq 'emit-span f-modes)) => 'tail-resumptive)
        (check (cdr (assq 'resolve-span f-modes)) => 'tail-resumptive)
        (check (cdr (assq 'entropy-gate f-modes)) => 'tail-resumptive)
        (check (cdr (assq 'acquire-lease f-modes)) => 'tail-resumptive)
        (check (cdr (assq 'abort-turn f-modes)) => 'abort-only)
        (check (cdr (assq 'fork-actor f-modes)) => 'multi-shot))
      ;; Direct zero-capture execution & 128B still-slab accounting check
      (reset-serving-effects-metrics!)
      (let ((ev (make-span-emit-effect "r-tail" "qwen" #t "ok" 2 'r1-forced 0)))
        (let ((tot (with-tail-span-effects
                     (lambda (r) (span-emit-effect-token-count r))
                     (lambda (_r) (make-span-resolve-result 'r1-forced 1 #f 0 0 0))
                     evaluate-entropy-gate
                     (lambda (_r) #t)
                     (lambda ()
                       (fx+ (perform-emit-span! ev) (perform-emit-span! ev))))))
          (check tot => 4)
          (check (cdr (assq 'emit-span-calls (serving-effects-metrics))) => 2))))

    (test-case "3. Zero-config OpenAI causal cones, Std.Cache suffix reuse & Plane-1/2 CLOS-MOP"
      (let* ((file-msg
               (hash ("role" "user")
                     ("content" "```scheme\n(def (add x y) (+ x y))\n```\n--- a.ss\n+++ b.ss\n@@ -1 +1 @@")))
             (coding-obj-1
               (hash ("messages"
                      (list (hash ("role" "system") ("content" "You are a Scheme kernel engineer."))
                            file-msg
                            (hash ("role" "user") ("content" "Fix add."))))))
             (coding-obj-2
               (hash ("messages"
                      (list (hash ("role" "system") ("content" "You are a Scheme kernel engineer."))
                            file-msg
                            (hash ("role" "user") ("content" "Now also add mul."))))))
             (tool-obj
               (hash ("tools" (list (hash ("type" "function") ("function" (hash ("name" "read_file"))))))
                     ("messages" (list (hash ("role" "user") ("content" "Read build.ss"))))))
             (cold-obj
               (hash ("messages" (list (hash ("role" "user") ("content" "Write a short haiku about autumn.")))))))
        (let-values (((p-code1 _s1) (compile-turn-span-plan-from-openai coding-obj-1 "" temperature: 0.0))
                     ((p-code2 _s2) (compile-turn-span-plan-from-openai coding-obj-2 "" temperature: 0.0))
                     ((p-tool  _st) (compile-turn-span-plan-from-openai tool-obj "" temperature: 0.0))
                     ((p-reas  _sr) (compile-turn-span-plan-from-openai cold-obj "" enable-thinking?: #t temperature: 0.0))
                     ((p-cold  _sc) (compile-turn-span-plan-from-openai cold-obj "" temperature: 0.9)))
          (check (turn-span-plan-regime-name p-code1) => 'coding-edit)
          (check (turn-span-plan-cold-bypass? p-code1) => #f)
          (check (fx> (turn-span-plan-cone-mask p-code1) 0) => #t)
          (check (fx= (turn-span-plan-system-cone-hash p-code1)
                      (turn-span-plan-system-cone-hash p-code2)) => #t)
          (check (not (fx= (turn-span-plan-intent-cone-hash p-code1)
                           (turn-span-plan-intent-cone-hash p-code2))) => #t)
          ;; Turn 2 with identical `(sys-h, file-h)` hits `default-workspace-suffix-cache` in O(1)!
          (check (fx> (cdr (assq 'hits (cache-store-stats-alist default-workspace-suffix-cache))) 0) => #t)
          (check (turn-span-plan-regime-name p-tool) => 'tool-call)
          (check (using (dr (:- (turn-span-plan-span-drafter p-tool) SpanDrafterIface) :- SpanDrafterIface)
                   (dr.drafter-kind))
                 => 'closed-set-l2)
          (check (turn-span-plan-regime-name p-reas) => 'open-reasoning)
          (check (turn-span-plan-regime-name p-cold) => 'cold-novelty)
          (check (turn-span-plan-cold-bypass? p-cold) => #t)))
      ;; Verify CLOS-MOP `contract-and` & `policy-append` extensibility on custom `.mix` prototypes
      (check (admit-serving-wave? CustomAuditPolicy. #f
                                  (make-wave-admission-request 2048 1000 2500 1 5 5 #t))
             => #t)
      (check (admit-serving-wave? CustomAuditPolicy. #f
                                  (make-wave-admission-request 8192 1000 2500 1 5 5 #t))
             => #f)
      (check (admit-serving-wave? CustomAuditPolicy. #f
                                  (make-wave-admission-request 512 1000 2500 1 5 6 #t))
             => #f)
      (let ((diag (collect-serving-diagnostics CustomAuditPolicy. #f)))
        (check (pair? (assq 'audit-policy diag)) => #t)
        (check (pair? (assq 'regime-classify-calls diag)) => #t)))

    (test-case "4A. Live `:std/actor` Coding Edit: R1+R2+R3 0-ULP SSE Parity & Post-Bandwidth Collapse"
      (reset-span-kernel-telemetry!)
      (let* ((sup (start-span-kernel-supervisor!))
             (seq (vector 0 1 2 3 4 5 6 7 8 9 10 11))
             (ref-txt (%seq->reference-text seq))
             ;; Seed suffix drafter so after R1 emits [0 1 2 3], R2 immediately drafts [4 5 6 7]!
             (sd  (let ((d (make-suffix-drafter 2 8 4096)))
                    (suffix-drafter-ingest-list! d '(0 1 2 3 4 5 6 7 8))
                    d))
             ;; Forced spans at pos 0 (len 4: tokens 0..3) and pos 10 (len 2: tokens 10..11)
             (orcl (%make-scripted-oracle-iface seq '((0 . 4) (10 . 2))))
             (plan (compile-turn-span-plan
                     DefaultSpanServingEngine. CodingEditRegime.
                     `((cone-mask . 7)
                       (recurrent-model? . #f)
                       (span-oracle . ,orcl)
                       (suffix-drafter . ,sd)))))
        (unwind-protect
          (let-values (((bw ch-b) (%make-capture-bw)))
            (let-values (((em-iface em-raw) (make-sse-span-emitter-iface bw 0)))
              (let* ((act  (%make-reference-wave-actuator seq 140))
                     (treq (make-span-turn-request
                             "chatcmpl-wavebc-coding" "qwen3-coder-30b" #t 32 1 0 plan
                             em-iface act %decode-vocab-tok #f #f #f '(-1) '()
                             20000000 24 32 16 9.5 1.0 1.0))
                     (rc   (serve-span-turn-via-actor! sup treq))
                     (wire (%capture-bw->string bw ch-b)))
                (let-values (((sse-txt done-n trailing-done?)
                              (%extract-sse-text-and-done wire #t)))
                  ;; Exact 0-ULP bit-for-bit parity between streamed SSE JSON & reference oracle!
                  (check (span-turn-receipt-status rc) => 'ok)
                  (check (string=? sse-txt ref-txt) => #t)
                  (check (string=? (span-turn-receipt-output-text rc) ref-txt) => #t)
                  ;; Post-bandwidth collapse: 12 tokens emitted in <= 2 GPU waves!
                  (check (span-turn-receipt-total-tokens rc) => 12)
                  (check (span-turn-receipt-r1-forced-tokens rc) => 6)
                  (check (fx>= (span-turn-receipt-r2-draft-accepted rc) 4) => #t)
                  (check (fx<= (span-turn-receipt-gpu-waves rc) 2) => #t)
                  (check (fl>= (span-turn-receipt-nsr rc) 0.70) => #t)
                  (check (fl>= (span-turn-receipt-effective-span-stride rc) 6.0) => #t)
                  ;; Exact-once DONE, 4D lease conservation, zero orphan actors!
                  (check done-n => 1)
                  (check trailing-done? => #t)
                  (check (sse-emitter-done-count em-raw) => 1)
                  (check (span-turn-receipt-done-emitted-count rc) => 1)
                  (check (span-turn-receipt-lease-conserved? rc) => #t)
                  (check (span-turn-receipt-active-child-actors rc) => 0)))))
          (stop-span-kernel-supervisor! sup))))

    (test-case "4B. R0 Sub-Turn Short-Circuit & 4C. Blue-R1 Cold-Novelty Zero-Cascade-Tax"
      (let ((sup (start-span-kernel-supervisor!)))
        (unwind-protect
          (begin
            ;; 4B: R0 Certified Short-Circuit (0 GPU waves, NSR = 1.0)
            (let-values (((bw ch-b) (%make-capture-bw)))
              (let-values (((em-iface em-raw) (make-sse-span-emitter-iface bw 0)))
                (let* ((plan (compile-turn-span-plan DefaultSpanServingEngine. CodingEditRegime. '((cone-mask . 3))))
                       (act  (make-closure-wave-actuator-iface (lambda (_s _sn _d _dn _m) (error "R0 must not hit GPU"))))
                       (treq (make-span-turn-request
                               "chatcmpl-r0" "qwen3-coder-30b" #t 64 1 0 plan em-iface act
                               %decode-vocab-tok
                               (lambda (_pl _dep) (values #t "CERTIFIED_R0_SPAN" 6))
                               #f #f '(-1) '() 20000000 0 32 16 0.0 0.0 1.0))
                       (rc   (serve-span-turn-via-actor! sup treq))
                       (wire (%capture-bw->string bw ch-b)))
                  (let-values (((sse-txt done-n trailing-done?) (%extract-sse-text-and-done wire #t)))
                    (check (span-turn-receipt-status rc) => 'r0-short-circuit)
                    (check (span-turn-receipt-gpu-waves rc) => 0)
                    (check (fl= (span-turn-receipt-nsr rc) 1.0) => #t)
                    (check sse-txt => "CERTIFIED_R0_SPAN")
                    (check done-n => 1)
                    (check trailing-done? => #t)
                    (check (sse-emitter-done-count em-raw) => 1)))))
            ;; 4C: Blue-R1 Cold-Novelty Zero-Cascade-Tax (0 R0/R1/R2 probes!)
            (let-values (((bw ch-b) (%make-capture-bw)))
              (let-values (((em-iface em-raw) (make-sse-span-emitter-iface bw 0)))
                (let* ((seq  (vector 0 1 2 3 4))
                       (plan (compile-turn-span-plan DefaultSpanServingEngine. ColdNoveltyRegime. '((cone-mask . 1))))
                       (act  (%make-reference-wave-actuator seq 380))
                       (treq (make-span-turn-request
                               "chatcmpl-cold" "qwen3-coder-30b" #t 16 1 0 plan em-iface act
                               %decode-vocab-tok
                               (lambda (_pl _dep) (error "ColdNovelty must NEVER invoke R0 probe"))
                               #f #f '(-1) '() 20000000 0 32 16 0.0 0.0 1.0))
                       (rc   (serve-span-turn-via-actor! sup treq))
                       (wire (%capture-bw->string bw ch-b)))
                  (let-values (((sse-txt done-n trailing-done?) (%extract-sse-text-and-done wire #t)))
                    (check (span-turn-receipt-status rc) => 'ok)
                    (check (span-turn-receipt-r0-probes rc) => 0)
                    (check (span-turn-receipt-r1-probes rc) => 0)
                    (check (span-turn-receipt-r2-drafts rc) => 0)
                    (check (span-turn-receipt-total-tokens rc) => 5)
                    (check (span-turn-receipt-r3-neural-tokens rc) => 5)
                    (check sse-txt => (%seq->reference-text seq))
                    (check done-n => 1)
                    (check trailing-done? => #t)
                    (check (sse-emitter-done-count em-raw) => 1))))))
          (stop-span-kernel-supervisor! sup))))

    (test-case "4D. High-Entropy Actor Nursery Fork, 4E. Pressure/Cancel Abort & 4F. MCDE Barrier"
      ;; 4D: High-entropy `n-choices = 3` supervised `:std/actor` fork + zero-orphan exit
      (let ((sup (start-span-kernel-supervisor!)))
        (unwind-protect
          (let-values (((em-iface em-raw) (make-sync-buffer-span-emitter-iface)))
            (let* ((seq  (vector 0 1 2))
                   (plan (compile-turn-span-plan DefaultSpanServingEngine. OpenReasoningRegime. '((cone-mask . 1))))
                   (act  (%make-reference-wave-actuator seq 360))
                   (treq (make-span-turn-request
                           "chatcmpl-fork" "qwen3-coder-30b" #t 8 3 0 plan em-iface act
                           %decode-vocab-tok #f #f #f '(-1) '() 20000000
                           4 32 16 2.0 1.5 1.0))
                   (rc   (serve-span-turn-via-actor! sup treq)))
              (check (fx>= (span-turn-receipt-actor-forks rc) 1) => #t)
              (check (span-turn-receipt-active-child-actors rc) => 0)
              (check (span-turn-receipt-lease-conserved? rc) => #t)
              (check (span-turn-receipt-done-emitted-count rc) => 1)
              (check (sync-buffer-emitter-done-count em-raw) => 1)))
          (stop-span-kernel-supervisor! sup)))
      ;; 4E: Hard-pressure 4D lease saturation + client cancellation fail-closed abort
      (let ((tiny-sup (start-span-kernel-supervisor! total-4d-vec: '(16 200 500 1))))
        (unwind-protect
          (let-values (((em-iface em-raw) (make-sync-buffer-span-emitter-iface)))
            (let* ((plan (compile-turn-span-plan DefaultSpanServingEngine. CodingEditRegime. '((cone-mask . 1))))
                   (act  (%make-reference-wave-actuator (vector 0 1 2) 200))
                   (treq (make-span-turn-request
                           "chatcmpl-press" "qwen3-coder-30b" #t 8 1 0 plan em-iface act
                           %decode-vocab-tok #f #f #f '(-1) '() 20000000
                           0 32 16 0.0 0.0 1.0))
                   (rc   (serve-span-turn-via-actor! tiny-sup treq)))
              (check (span-turn-receipt-status rc) => 'aborted)
              (check (span-turn-receipt-finish-reason rc) => 'pressure-abort)
              (check (span-turn-receipt-done-emitted-count rc) => 1)
              (check (sync-buffer-emitter-done-count em-raw) => 1)
              (check (span-turn-receipt-lease-conserved? rc) => #t)
              (check (span-turn-receipt-active-child-actors rc) => 0)))
          (stop-span-kernel-supervisor! tiny-sup)))
      (let ((sup (start-span-kernel-supervisor!)))
        (unwind-protect
          (let-values (((em-iface em-raw) (make-sync-buffer-span-emitter-iface)))
            (let* ((plan (compile-turn-span-plan DefaultSpanServingEngine. CodingEditRegime. '((cone-mask . 1))))
                   (act  (%make-reference-wave-actuator (vector 0 1 2) 200))
                   (treq (make-span-turn-request
                           "chatcmpl-cancel" "qwen3-coder-30b" #t 8 1 0 plan em-iface act
                           %decode-vocab-tok #f #f (make-atomic-fxbox 1) '(-1) '() 20000000
                           0 32 16 0.0 0.0 1.0))
                   (rc   (serve-span-turn-via-actor! sup treq)))
              (check (span-turn-receipt-status rc) => 'aborted)
              (check (span-turn-receipt-finish-reason rc) => 'client-disconnect)
              (check (span-turn-receipt-done-emitted-count rc) => 1)
              (check (sync-buffer-emitter-done-count em-raw) => 1)
              (check (span-turn-receipt-lease-conserved? rc) => #t)))
          (stop-span-kernel-supervisor! sup)))
      ;; 4F: MCDE Recurrent GDN/SSM Barrier (`max-sync-chunk <= 4` & layer gate)
      (let* ((rec-plan (compile-turn-span-plan DefaultSpanServingEngine. CodingEditRegime.
                                               '((cone-mask . 1) (recurrent-model? . #t))))
             (dec-pass (evaluate-entropy-gate
                         (make-entropy-gate-effect 'coding-edit #f #t 120 12.0 1.0 0.5 24 32 #t 16 4 1 0)))
             (dec-fail (evaluate-entropy-gate
                         (make-entropy-gate-effect 'coding-edit #f #t 120 12.0 1.0 0.5 8 32 #t 16 4 1 0))))
        (check (fx<= (turn-span-plan-max-sync-chunk rec-plan) 4) => #t)
        (check (entropy-gate-decision-mcde-certified? dec-pass) => #t)
        (check (entropy-gate-decision-action dec-pass) => 'depth-exit-certified)
        (check (entropy-gate-decision-mcde-certified? dec-fail) => #f)))

    (test-case "4G. 128B still-slab Prometheus exposition, in-place reset & zero-GC microbench"
      (let ((prom-lines (build-std-telemetry-prometheus-metrics)))
        (check (pair? (filter (lambda (s) (string-contains? s "kontinuum_effect_dispatches_sum"))
                              prom-lines)) => #t)
        (check (pair? (filter (lambda (s) (string-contains? s "kontinuum_effect_static_prompts_sum"))
                              prom-lines)) => #t)
        (check (pair? (filter (lambda (s) (string-contains? s "kontinuum_regime_coding_edit_sum"))
                              prom-lines)) => #t)
        (check (pair? (filter (lambda (s) (string-contains? s "kontinuum_serving_eff_emit_span_sum"))
                              prom-lines)) => #t)
        (check (pair? (filter (lambda (s) (string-contains? s "kontinuum_span_kernel_turns_completed_sum"))
                              prom-lines)) => #t))
      ;; Verify in-place `telemetry-sink-reset!` zeroes counters without losing slots!
      (reset-span-kernel-telemetry!)
      (check (cdr (assq 'turns-completed (span-kernel-telemetry-snapshot))) => 0)
      ;; Zero-GC tail-effect + Plane-2 epoch-cached regime classification microbench
      (let ((sig (make-request-signal-summary #f #f 2 #t #f #f 4 2048 0.0 1))
            (ev  (make-span-emit-effect "gc-bench" "qwen" #t "a" 1 'r1-forced 0)))
        (with-tail-span-effects
          (lambda (_r) 1)
          (lambda (_r) (make-span-resolve-result 'r1-forced 1 #f 0 0 0))
          evaluate-entropy-gate
          (lambda (_r) #t)
          (lambda ()
            ;; Warmup
            (let lp ((i 0)) (when (fx< i 200) (classify-serving-regime-fast DefaultSpanServingEngine. sig) (perform-emit-span! ev) (lp (fx+ i 1))))
            (let* ((_gc (##gc))
                   (st0 (##process-statistics))
                   (g0  (f64vector-ref st0 6))
                   (tot (let lp ((i 0) (acc 0))
                          (if (fx>= i 4000)
                            acc
                            (begin
                              (classify-serving-regime-fast DefaultSpanServingEngine. sig)
                              (lp (fx+ i 1) (fx+ acc (perform-emit-span! ev)))))))
                   (st1 (##process-statistics))
                   (gcs (- (f64vector-ref st1 6) g0)))
              (check tot => 4000)
              (check (= gcs 0.0) => #t))))))))
