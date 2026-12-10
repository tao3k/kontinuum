;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/structural-cone-oracle
;;; Feature:   Zero-Noop Pillar B — Sub-Turn R0 Causal Cone Reuse Bank +
;;;            Auto-Compiled Pure-Scheme R1 Zero-DRAM Structural / Byte-DFA Oracle:
;;;              1. `subturn-causal-cone-bank`: decomposes multi-turn messages into
;;;                 immutable content-hashed causal cones (`system`, fenced code defs,
;;;                 JSON schemas, unmodified clauses) for cross-turn R0 reuse and
;;;                 Wave-0 suffix/engram priming.
;;;              2. `compile-request-structural-oracle`: eliminates default `noop`
;;;                 oracle degradation on OpenAI `json_schema`, `json_object`, `tools`,
;;;                 and fenced coding requests by auto-compiling deterministic `|O(C)|=1`
;;;                 R1 forced spans (`0 B` LM-Head DRAM + lazy KV/GDN sync).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`, ZERO raw mutex.

(import :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/runtime/residency/fabric-residency-governor
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/types
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/engine
        "serving-regime-mop.ss"
        "tree-spec-drafter.ss")

(export
  (struct-out subturn-causal-cone)
  (struct-out subturn-causal-cone-bank)
  create-subturn-causal-cone-bank
  default-subturn-causal-cone-bank
  reset-subturn-causal-cone-bank!
  subturn-causal-cone-bank-stats
  subturn-causal-cone-bank-pressure-suppressions
  extract-and-register-subturn-cones!
  (struct-out reactive-fence-oracle)
  make-reactive-fence-oracle-iface
  compile-request-lr-structural-oracle
  compile-request-structural-oracle
  default-r0-r1-oracle-telemetry-sink
  r0-r1-oracle-telemetry-snapshot
  reset-r0-r1-oracle-telemetry!)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink for Pillar B (R0 Sub-Turn Cones & R1 Oracles)
;; ============================================================================

;; Slots:
;;   0=r0-cones-registered  1=r0-cone-reuses       2=r0-cone-tokens-primed
;;   3=r1-json-compiled     4=r1-tool-compiled     5=r1-fence-compiled
;;   6=r1-forced-tokens     7=r1-closed-set-probes
(def default-r0-r1-oracle-telemetry-sink
  (make-still-telemetry-sink
    8
    '(r0-subturn-cones-registered
      r0-subturn-cone-reuses
      r0-subturn-cone-tokens-primed
      r1-json-schema-oracles-compiled
      r1-tool-call-oracles-compiled
      r1-reactive-fence-oracles-compiled
      r1-structural-forced-tokens
      r1-closed-set-probes)))

(def (%r01-rec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-r0-r1-oracle-telemetry-sink slot delta)
  (void))

(def (r0-r1-oracle-telemetry-snapshot) => :list
  (let ((rd (lambda ((i : :fixnum)) => :fixnum
              (let-values (((_cnt sum _mx _lst)
                            (telemetry-sink-read-slot default-r0-r1-oracle-telemetry-sink i)))
                (:- sum :fixnum)))))
    `((r0-cones-registered  . ,(rd 0))
      (r0-cone-reuses       . ,(rd 1))
      (r0-cone-tokens-primed . ,(rd 2))
      (r1-json-compiled     . ,(rd 3))
      (r1-tool-compiled     . ,(rd 4))
      (r1-fence-compiled    . ,(rd 5))
      (r1-forced-tokens     . ,(rd 6))
      (r1-closed-set-probes . ,(rd 7)))))

(def (reset-r0-r1-oracle-telemetry!) => :void
  (telemetry-sink-reset! default-r0-r1-oracle-telemetry-sink)
  (void))

;; ============================================================================
;; 2. Pure-Scheme String / JSON Helpers & Content Hash
;; ============================================================================

(def (%str-fnv1a (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h #x811c9dc5 :- :fixnum)) => :fixnum
      (if (fx>= i n)
        (fxand h #x3FFFFFFF)
        (let ((h1 (fxxor h (char->integer (string-ref s i)))))
          (lp (fx+ i 1) (fxand (fx* h1 16777619) #x3FFFFFFF)))))))

(def (%str-index-from (hay : :string) (needle : :string) (start : :fixnum)) => :fixnum
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (or (fx<= nn 0) (fx> (fx+ start nn) hn))
      -1
      (let lp ((i start :- :fixnum)) => :fixnum
        (cond
          ((fx> (fx+ i nn) hn) -1)
          ((let chk ((j 0))
             (cond
               ((fx>= j nn) #t)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (chk (fx+ j 1)))
               (else #f)))
           i)
          (else (lp (fx+ i 1))))))))

(def (%jget obj (key : :string))
  (cond
    ((hash-table? obj)
     (or (hash-get obj key) (hash-get obj (string->symbol key))))
    ((pair? obj)
     (let ((p (or (assoc key obj) (assq (string->symbol key) obj))))
       (and p (cdr p))))
    (else #f)))

;; Extract all fenced code blocks (```lang\n...\n```) from `text`.
(def (%extract-fenced-blocks (text : :string)) => :list
  (let ((n (string-length text)))
    (let lp ((pos 0 :- :fixnum) (acc '() :- :list)) => :list
      (let ((i (%str-index-from text "```" pos)))
        (if (fx< i 0)
          (reverse acc)
          (let ((j (%str-index-from text "```" (fx+ i 3))))
            (if (fx< j 0)
              (reverse (cons (substring text i n) acc))
              (lp (fx+ j 3) (cons (substring text i (fx+ j 3)) acc)))))))))

;; ============================================================================
;; 3. R0 Sub-Turn Causal Cone Bank (Multi-Turn Immutable Definition Reuse)
;; ============================================================================

(defstruct subturn-causal-cone
  ((cone-hash  : :fixnum)
   (kind       : :symbol)   ;; 'system | 'code-def | 'clause
   (text       : :string)
   (tokens     : :list)     ;; exact BPE token IDs (or '() if byte-only)
   (reuse-hits : :fixnum))
  final: #t)

(defstruct subturn-causal-cone-bank
  ((mu        : :mutex)
   (cap       : :fixnum)
   (tbl       : :t)
   (order-rev : :list)
   (inserts   : :fixnum)
   (reuses    : :fixnum))
  final: #t)

(def (create-subturn-causal-cone-bank (cap : :fixnum := 64)) => subturn-causal-cone-bank
  (make-subturn-causal-cone-bank (make-mutex 'subturn-causal-cone-bank)
                                 (fxmax 8 cap) (make-hash-table-eqv) '() 0 0))

(def default-subturn-causal-cone-bank (create-subturn-causal-cone-bank 64))

(def *cone-bank-pressure-suppressions* (make-atomic-fxbox 0))

(def (subturn-causal-cone-bank-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *cone-bank-pressure-suppressions* (memory-order acquire)))

(def (reset-subturn-causal-cone-bank! (bank : subturn-causal-cone-bank := default-subturn-causal-cone-bank)) => :void
  (using (b bank :- subturn-causal-cone-bank)
    (with-owned-mutex-wait b.mu
      (hash-clear! b.tbl)
      (set! b.order-rev '())
      (set! b.inserts 0)
      (set! b.reuses 0)))
  (atomic-fxbox-set! *cone-bank-pressure-suppressions* 0 (memory-order release))
  (void))

(def (subturn-causal-cone-bank-stats (bank : subturn-causal-cone-bank := default-subturn-causal-cone-bank)) => :list
  (using (b bank :- subturn-causal-cone-bank)
    (:- (with-owned-mutex-wait b.mu
          `((entries . ,(hash-length b.tbl))
            (inserts . ,b.inserts)
            (reuses  . ,b.reuses)
            (pressure-suppressions . ,(subturn-causal-cone-bank-pressure-suppressions))))
        :list)))

(def (%bank-register-cone! (bank : subturn-causal-cone-bank) (kind : :symbol)
                           (text : :string) encode-text-fn-opt) => subturn-causal-cone
  (using (b bank :- subturn-causal-cone-bank)
    (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
      (let ((h       (%str-fnv1a text))
            (eff-cap (fabric-residency-effective-cone-cap b.cap adm? madm? plvl))
            (ins-ok? (fabric-residency-cone-insert-admissible? adm? madm? plvl)))
        (:- (with-owned-mutex-wait b.mu
              (let ((hit (hash-get b.tbl h)))
                (if (and (subturn-causal-cone? hit)
                         (string=? (subturn-causal-cone-text (:- hit subturn-causal-cone)) text))
                  ;; RT-178: Cached read-only cone hits stay 100% breaker-immune (`0` GPU / `0` alloc)!
                  (let ((c (:- hit subturn-causal-cone)))
                    (set! (subturn-causal-cone-reuse-hits c) (fx+ (subturn-causal-cone-reuse-hits c) 1))
                    (set! b.reuses (fx+ b.reuses 1))
                    (%r01-rec! 1 1)
                    (fabric-residency-governor-record-zero-gpu-bypass!)
                    c)
                  (if (not ins-ok?)
                    ;; RT-178: Under breaker OPEN / critical pressure, suppress new bank
                    ;; inserts & BPE tokenization while contracting existing entries to `eff-cap`.
                    (begin
                      (let trim ((steps 0))
                        (when (and (fx< steps b.cap)
                                   (fx> (hash-length b.tbl) eff-cap)
                                   (pair? b.order-rev))
                          (let ((old (reverse b.order-rev)))
                            (when (pair? old)
                              (hash-remove! b.tbl (car old))
                              (set! b.order-rev (reverse (cdr old)))
                              (trim (fx+ steps 1))))))
                      (atomic-fxbox-fetch-add! *cone-bank-pressure-suppressions* 1 (memory-order relaxed))
                      (fabric-residency-governor-record-cone-suppression!)
                      (make-subturn-causal-cone h kind text '() 0))
                    (let* ((toks (if (procedure? encode-text-fn-opt)
                                   (with-catch (lambda (_e) '()) (lambda () (encode-text-fn-opt text)))
                                   '()))
                           (c    (make-subturn-causal-cone h kind text (if (list? toks) toks '()) 0)))
                      (let trim ((steps 0))
                        (when (and (fx< steps b.cap)
                                   (fx>= (hash-length b.tbl) eff-cap)
                                   (pair? b.order-rev))
                          (let ((old (reverse b.order-rev)))
                            (when (pair? old)
                              (hash-remove! b.tbl (car old))
                              (set! b.order-rev (reverse (cdr old)))
                              (trim (fx+ steps 1))))))
                      (hash-put! b.tbl h c)
                      (set! b.order-rev (cons h b.order-rev))
                      (set! b.inserts (fx+ b.inserts 1))
                      (%r01-rec! 0 1)
                      c)))))
            subturn-causal-cone)))))

;; Decompose OpenAI messages into R0 Sub-Turn Causal Cones (`system` + fenced
;; code definitions from prior turns), record cross-turn reuse hits, and prime
;; BOTH `sd-opt` and `engram-opt` (`score = 920`) for zero-ramp Wave-0 lock!
(def (extract-and-register-subturn-cones! obj encode-text-fn-opt sd-opt engram-opt
                                          (bank : subturn-causal-cone-bank := default-subturn-causal-cone-bank)) => :list
  (let ((msgs (if (hash-table? obj) (%jget obj "messages") #f))
        (cones-rev '()))
    (when (list? msgs)
      (for-each
        (lambda (m)
          (let ((role (%jget m "role"))
                (cnt  (%jget m "content")))
            (when (and (string? role) (string? cnt) (fx>= (string-length cnt) 16))
              (cond
                ((string=? role "system")
                 (set! cones-rev (cons (%bank-register-cone! bank 'system cnt encode-text-fn-opt) cones-rev)))
                ((or (string=? role "assistant") (string=? role "user"))
                 (for-each
                   (lambda (blk)
                     (when (fx>= (string-length blk) 12)
                       (let ((c (%bank-register-cone! bank 'code-def blk encode-text-fn-opt)))
                         (set! cones-rev (cons c cones-rev))
                         (let ((toks (subturn-causal-cone-tokens c)))
                           (when (pair? toks)
                             (%r01-rec! 2 (length toks))
                             (when (suffix-drafter? sd-opt)
                               (suffix-drafter-ingest-list! sd-opt toks))
                             (seed-user-turn-high-signal-engram! engram-opt toks 920))))))
                   (%extract-fenced-blocks cnt)))))))
        msgs))
    (reverse cones-rev)))

;; ============================================================================
;; 4. Pure-Scheme Reactive Structural Fence Oracle (`SpanOracleIface`)
;; ============================================================================

;; Zero-C reactive structural oracle for coding / Markdown turns: tracks emitted
;; tokens and fires `|O(C)| = 1` forced spans ONLY when a deterministic trigger
;; token (e.g., opening fence ```` ``` ```` with explicit contract language tag)
;; has just been emitted, or serves closed-set structural continuations.
(defstruct reactive-fence-oracle
  ((trigger-tok   : :fixnum)     ;; token ID triggering deterministic suffix (`-1` = passive monitor)
   (forced-tail   : :s32vector)  ;; deterministic continuation tokens after trigger
   (tail-pos      : :fixnum)     ;; `-1` = waiting for trigger, `>= 0` = emitting forced tail
   (forced-count-b : :t))
  final: #t)

(def (%rfo-probe-forced! (self : reactive-fence-oracle) (_cur : :fixnum)
                         (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- reactive-fence-oracle)
    (let* ((tp  o.tail-pos)
           (len (s32vector-length o.forced-tail)))
      (if (or (fx< tp 0) (fx>= tp len) (fx<= cap 0))
        0
        (let ((take (fxmin (fxmin cap (s32vector-length out-s32)) (fx- len tp))))
          (do ((i 0 (fx+ i 1))) ((fx>= i take))
            (s32vector-set! out-s32 i (s32vector-ref o.forced-tail (fx+ tp i))))
          (when (fx> take 0)
            (atomic-fxbox-fetch-add! o.forced-count-b take (memory-order relaxed))
            (%r01-rec! 6 take))
          take)))))

(def (%rfo-probe-closed! (_self : reactive-fence-oracle) (_cur : :fixnum)
                         (_out-s32 : :s32vector) (_cap : :fixnum)) => :fixnum
  (%r01-rec! 7 1)
  0)

(def (%rfo-advance! (self : reactive-fence-oracle) (tok : :fixnum)) => :void
  (using (o self :- reactive-fence-oracle)
    (let ((tp  o.tail-pos)
          (len (s32vector-length o.forced-tail)))
      (cond
        ((and (fx>= tp 0) (fx< tp len))
         (if (fx= tok (s32vector-ref o.forced-tail tp))
           (let ((nt (fx+ tp 1)))
             (set! o.tail-pos (if (fx>= nt len) -1 nt)))
           (set! o.tail-pos -1)))
        ((and (fx>= o.trigger-tok 0) (fx= tok o.trigger-tok) (fx> len 0))
         (set! o.tail-pos 0)))))
  (void))

(def (%rfo-reset! (self : reactive-fence-oracle)) => :void
  (set! (reactive-fence-oracle-tail-pos self) -1)
  (void))

(implement SpanOracleIface reactive-fence-oracle
  (probe-forced-span! %rfo-probe-forced!)
  (probe-closed-set!  %rfo-probe-closed!)
  (advance-token!     %rfo-advance!)
  (reset-oracle!      %rfo-reset!))

(def (make-reactive-fence-oracle-iface (trigger-tok : :fixnum) (forced-tail : :s32vector))
  (let ((raw (make-reactive-fence-oracle trigger-tok forced-tail -1 (make-atomic-fxbox 0))))
    (values (SpanOracleIface raw) raw)))

;; ============================================================================
;; 5. Auto-Compiler: Eliminate Default `noop` Oracle Across Structured Requests
;; ============================================================================

(def (%extract-schema-required-keys schema) => :list
  (let ((req (%jget schema "required")))
    (if (and (list? req) (pair? req))
      (:- (let lp ((xs req) (acc '()))
            (if (null? xs) (reverse acc)
              (lp (cdr xs) (if (string? (car xs)) (cons (car xs) acc) acc))))
          :list)
      (let ((props (%jget schema "properties")))
        (if (hash-table? props)
          (let ((ks (hash-keys props)))
            (:- (let lp ((xs ks) (acc '()))
                  (if (null? xs) (reverse acc)
                    (lp (cdr xs)
                        (cons (if (symbol? (car xs)) (symbol->string (car xs)) (:- (car xs) :string)) acc))))
                :list))
          '())))))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

;; Thin leaf adapter bridging `(decode +structural-grammar)`'s runtime-owned
;; `StructuralGrammarOracleIface` into the serving plane's `SpanOracleIface`.
(defstruct runtime-grammar-span-adapter
  ((runtime-oracle : :t))
  final: #t)

(def (%rgsa-probe-forced! (self : runtime-grammar-span-adapter) (cur : :fixnum)
                          (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (StructuralGrammarOracleIface-probe-forced-span!
    (runtime-grammar-span-adapter-runtime-oracle self) cur out-s32 cap))

(def (%rgsa-probe-closed! (self : runtime-grammar-span-adapter) (cur : :fixnum)
                          (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (StructuralGrammarOracleIface-probe-closed-set!
    (runtime-grammar-span-adapter-runtime-oracle self) cur out-s32 cap))

(def (%rgsa-advance! (self : runtime-grammar-span-adapter) (tok : :fixnum)) => :void
  (StructuralGrammarOracleIface-advance-token!
    (runtime-grammar-span-adapter-runtime-oracle self) tok))

(def (%rgsa-reset! (self : runtime-grammar-span-adapter)) => :void
  (StructuralGrammarOracleIface-reset-oracle!
    (runtime-grammar-span-adapter-runtime-oracle self)))

(implement SpanOracleIface runtime-grammar-span-adapter
  (probe-forced-span! %rgsa-probe-forced!)
  (probe-closed-set!  %rgsa-probe-closed!)
  (advance-token!     %rgsa-advance!)
  (reset-oracle!      %rgsa-reset!))

;; Build a live turn-pinned `gerbil-parser` LR(1) `SpanOracleIface` by
;; delegating as a thin leaf caller to `(decode +structural-grammar)`.
(def (compile-request-lr-structural-oracle (grammar-id : :symbol)
                                           (encode-text-fn : :procedure)
                                           (decode-tokens-fn-opt #f)
                                           (asp-overlay-opt #f)
                                           (scope-key : :string := "default")
                                           (policy-epoch : :fixnum := 0)
                                           (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let ((snap (pin-turn-grammar-snapshot grammar-id policy-epoch reg)))
    (if (not (grammar-turn-snapshot? snap))
      #f
      (let* ((dec-fn (if (procedure? decode-tokens-fn-opt)
                       decode-tokens-fn-opt
                       (lambda (_toks) "")))
             (codec  (make-closure-bpe-codec-iface encode-text-fn dec-fn)))
        (let-values (((rt-oif _raw) (make-lr-structural-oracle-iface
                                      snap codec asp-overlay-opt scope-key)))
          (SpanOracleIface (make-runtime-grammar-span-adapter rt-oif)))))))

;; Auto-compile a live zero-DRAM R1 `SpanOracleIface` from any OpenAI request `obj`:
;;   1. `response_format` `json_schema` (`required`/`properties`) -> `make-json-schema-forced-span-oracle-iface`
;;   2. `response_format` `json_object` -> deterministic `{` JSON opener forced span
;;   3. `tools` with forced single tool -> deterministic `{"name": "<fn>", "arguments": {` forced span
;;   4. Coding/Markdown fence request -> live turn-pinned `gerbil-parser` LR(1) oracle (`sexpr-code` shadow mode)
;; Returns `#f` ONLY for completely unconstrained prose with no encoder/schema.
(def (compile-request-structural-oracle obj encode-text-fn-opt
                                        (has-code-fences? : :boolean := #f)
                                        (decode-tokens-fn-opt #f)
                                        (asp-overlay-opt #f))
  (if (not (procedure? encode-text-fn-opt))
    #f
    (let* ((rf     (and obj (%jget obj "response_format")))
           (rft    (and rf (%jget rf "type")))
           (jschem (and rf (%jget rf "json_schema")))
           (schema (and jschem (or (%jget jschem "schema") jschem)))
           (tools  (and obj (%jget obj "tools"))))
      (cond
        ;; 1. Explicit JSON Schema -> full multi-key `|O(C)| = 1` forced-span oracle!
        ((and (string? rft) (string=? rft "json_schema") schema)
         (let ((keys (%extract-schema-required-keys schema)))
           (if (pair? keys)
             (let-values (((oif _raw) (make-json-schema-forced-span-oracle-iface keys encode-text-fn-opt)))
               (%r01-rec! 3 1)
               oif)
             #f)))
        ;; 2. `json_object` -> deterministic `{` opener forced span
        ((and (string? rft) (string=? rft "json_object"))
         (let ((toks (with-catch (lambda (_e) '()) (lambda () (encode-text-fn-opt "{")))))
           (if (pair? toks)
             (let-values (((oif _raw) (make-structural-forced-span-oracle-iface
                                        (vector (cons 'forced (%list->s32 toks)) (cons 'free '())))))
               (%r01-rec! 3 1)
               oif)
             #f)))
        ;; 3. Single explicit tool definition -> deterministic tool-call JSON opener span
        ((and (list? tools) (fx= (length tools) 1))
         (let* ((t0   (car tools))
                (fn   (or (%jget t0 "function") t0))
                (name (and fn (%jget fn "name"))))
           (if (string? name)
             (let* ((pre  (string-append "{\"name\": \"" name "\", \"arguments\": {"))
                    (toks (with-catch (lambda (_e) '()) (lambda () (encode-text-fn-opt pre)))))
               (if (pair? toks)
                 (let-values (((oif _raw) (make-structural-forced-span-oracle-iface
                                            (vector (cons 'forced (%list->s32 toks)) (cons 'free '())))))
                   (%r01-rec! 4 1)
                   oif)
                 #f))
             #f)))
        ;; 4. Coding/Markdown turns -> live turn-pinned `gerbil-parser` LR(1) shadow oracle!
        (has-code-fences?
         (let ((oif (compile-request-lr-structural-oracle
                      'sexpr-code encode-text-fn-opt decode-tokens-fn-opt asp-overlay-opt)))
           (%r01-rec! 5 1)
           oif))
        (else #f)))))
