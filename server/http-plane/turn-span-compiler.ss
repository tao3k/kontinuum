;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/turn-span-compiler
;;; Feature:   Zero-Config Transparent OpenAI Request Decomposer, `Std.Cache`
;;;            Workspace Suffix-Automaton Store, Zero-Alloc `LiveSseSpanEmitter`
;;;            (`SpanEmitterIface` over `LiveSseEncoderIface`), and Unified
;;;            Span-First Actor-Effect HTTP Entrypoint Bridge.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/io
        :std/interface
        :std/net/http/server
        :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/types
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops +fnv32-offset+ fnv32-string)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/drafter
        :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/oracle
        :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/server/scheduler-plane/substrate-wave-actuator
        :tao3k/kontinuum/server/compute-plane/device-span-wave-actuator
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        "epistemic-short-circuit-adapter.ss"
        "http-five-tier-router.ss")

(export
  (struct-out live-sse-span-emitter)
  make-live-sse-span-emitter-iface live-sse-emitter-done-count live-sse-emitter-flushed-watermark
  decompose-openai-messages-cones default-workspace-suffix-cache WorkspaceSuffixCacheCollector.
  workspace-suffix-drafter-for-turn! compile-turn-span-plan-from-openai
  default-http-span-kernel-supervisor reset-default-http-span-kernel-supervisor!
  serve-openai-span-turn-actor! try-serve-openai-span-fast-path! try-serve-openai-zero-gpu-under-pressure!
  default-http-mcone-hole-supervisor reset-default-http-mcone-hole-supervisor!
  compile-mcone-hole-dag-from-openai serve-openai-mcone-turn-actor!
  default-http-fastweight-supervisor reset-default-http-fastweight-supervisor!
  serve-openai-fastweight-turn-actor!
  default-http-bitplane-fw-supervisor reset-default-http-bitplane-fw-supervisor!
  serve-openai-bitplane-fw-turn-actor! try-match-openai-symbolic-fastweight
  ensure-http-live-convergence-armed! default-http-live-convergence-supervisor
  reset-default-http-live-convergence-supervisor! serve-openai-live-convergence-turn!
  (import: "http-five-tier-router.ss"))

;; ============================================================================
;; 1. Zero-Alloc `LiveSseSpanEmitter` Implementing `SpanEmitterIface`
;; ============================================================================

;; REQ-DELC-66: Wait-free CAS-drained SSE span emitter (ZERO `write-mu` mutex!).
(defstruct live-sse-span-emitter
  ((writer         : BufferedWriter)
   (span-drain     : lock-free-span-drain)
   (encoder        : :t)              ;; `LiveSseEncoderIface`
   (wire-ring      : still-wire-ring)
   (choice-idx     : :fixnum)
   (done-b         : :t)              ;; atomic-fxbox exact-once DONE fence
   (bytes-b        : :t)              ;; atomic-fxbox
   (frames-b       : :t)              ;; atomic-fxbox
   (flushed-toks-b : :t))             ;; atomic-fxbox monotonic SSE flushed watermark
  final: #t)

(def (%live-sse-emit-borrowed! (e : live-sse-span-emitter)
                               (encode-into-fn : :procedure)
                               (fallback-fn : :procedure)
                               (watermark-delta : :fixnum := 0)) => :fixnum
  (using (em e :- live-sse-span-emitter)
    (if (not (fx= (atomic-fxbox-ref em.done-b (memory-order acquire)) 0))
      0
      (lock-free-span-drain-submit!
        em.span-drain
        'delta
        (lambda ()
          (if (not (fx= (atomic-fxbox-ref em.done-b (memory-order acquire)) 0))
            0
            (with-commit-barrier 'sse-wire-flush
              (lambda ()
                (let* ((ring em.wire-ring)
                       (nb   (let-values (((idx sbuf) (still-wire-ring-try-borrow-slot! ring)))
                               (if (fx>= idx 0)
                                 (with-cleanup-fast
                                   (still-wire-ring-release-slot! ring idx)
                                   (let ((n (:- (encode-into-fn (:- sbuf :u8vector)) :fixnum)))
                                     (if (fx>= n 0)
                                       (begin
                                         (BufferedWriter-write em.writer (:- sbuf :u8vector) 0 n)
                                         (BufferedWriter-flush em.writer)
                                         n)
                                       (let* ((u8 (:- (fallback-fn) :u8vector))
                                              (un (u8vector-length u8)))
                                         (BufferedWriter-write em.writer u8 0 un)
                                         (BufferedWriter-flush em.writer)
                                         un))))
                                 (let* ((u8 (:- (fallback-fn) :u8vector))
                                        (un (u8vector-length u8)))
                                   (BufferedWriter-write em.writer u8 0 un)
                                   (BufferedWriter-flush em.writer)
                                   un)))))
                  (when (fx> nb 0)
                    (atomic-fxbox-fetch-add! em.bytes-b nb (memory-order relaxed))
                    (atomic-fxbox-fetch-add! em.frames-b 1 (memory-order relaxed))
                    (when (fx> watermark-delta 0)
                      (atomic-fxbox-fetch-add! em.flushed-toks-b watermark-delta (memory-order release))))
                  nb)))))))))

(def (%live-sse-emit-delta! (self : live-sse-span-emitter)
                            (req-id : :string)
                            model-name
                            (is-chat? : :boolean)
                            (text : :string)) => :fixnum
  (let ((tlen (string-length text)))
    (if (fx<= tlen 0)
      0
      (using (e self :- live-sse-span-emitter)
        (let ((ts   (now-epoch-s))
              (enc  (:- e.encoder LiveSseEncoderIface))
              (dtok (fxmax 1 (fxquotient (fx+ tlen 3) 4))))
          (%live-sse-emit-borrowed!
            self
            (lambda (sbuf)
              (using (le enc :- LiveSseEncoderIface)
                (le.encode-delta-into! sbuf 0 is-chat? req-id ts model-name e.choice-idx text)))
            (lambda () (encode-live-sse-delta-u8 is-chat? req-id ts model-name e.choice-idx text))
            dtok))))))

(def (%live-sse-emit-tool! (self : live-sse-span-emitter)
                           (req-id : :string)
                           (model-name : :string)
                           tcalls meta usage) => :fixnum
  (using (e self :- live-sse-span-emitter)
    (if (not (fx= (atomic-fxbox-ref e.done-b (memory-order acquire)) 0))
      0
      (lock-free-span-drain-submit!
        e.span-drain
        'tool
        (lambda ()
          (if (not (fx= (atomic-fxbox-ref e.done-b (memory-order acquire)) 0))
            0
            (with-commit-barrier 'sse-wire-flush
              (lambda ()
                (write-sse-tool-call-deltas! e.writer req-id model-name tcalls meta usage e.choice-idx)
                (atomic-fxbox-fetch-add! e.frames-b 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! e.flushed-toks-b 1 (memory-order release))
                1))))))))

(def (%live-sse-emit-final! (self : live-sse-span-emitter)
                            (req-id : :string)
                            (model-name : :string)
                            (is-chat? : :boolean)
                            reason meta usage) => :fixnum
  (using (e self :- live-sse-span-emitter)
    (let ((rstr (if (symbol? reason) (symbol->string reason) (if (string? reason) reason "stop"))))
      (if (and (not meta) (not usage))
        (let ((ts  (now-epoch-s))
              (enc (:- e.encoder LiveSseEncoderIface)))
          (%live-sse-emit-borrowed!
            self
            (lambda (sbuf)
              (using (le enc :- LiveSseEncoderIface)
                (le.encode-meta-simple-into! sbuf 0 is-chat? req-id ts model-name e.choice-idx rstr)))
            (lambda () (encode-live-sse-meta-simple-u8 is-chat? req-id ts model-name e.choice-idx rstr))
            0))
        (if (not (fx= (atomic-fxbox-ref e.done-b (memory-order acquire)) 0))
          0
          (lock-free-span-drain-submit!
            e.span-drain
            'final
            (lambda ()
              (if (not (fx= (atomic-fxbox-ref e.done-b (memory-order acquire)) 0))
                0
                (with-commit-barrier 'sse-wire-flush
                  (lambda ()
                    (write-sse-meta-chunk! e.writer req-id (if (symbol? reason) reason 'stop)
                                           meta model-name usage e.choice-idx is-chat?)
                    (atomic-fxbox-fetch-add! e.frames-b 1 (memory-order relaxed))
                    1))))))))))

(def (%live-sse-emit-done! (self : live-sse-span-emitter)) => :fixnum
  (using (e self :- live-sse-span-emitter)
    (lock-free-span-drain-finish!
      e.span-drain
      (lambda ()
        (if (fx= (atomic-fxbox-swap! e.done-b 1 (memory-order acquire-release)) 0)
          (with-commit-barrier 'sse-wire-flush
            (lambda ()
              (let* ((enc (:- e.encoder LiveSseEncoderIface))
                     (db  (using (le enc :- LiveSseEncoderIface) (le.done-bytes)))
                     (dn  (u8vector-length db)))
                (BufferedWriter-write e.writer db 0 dn)
                (BufferedWriter-flush e.writer)
                (atomic-fxbox-fetch-add! e.bytes-b dn (memory-order relaxed))
                (atomic-fxbox-fetch-add! e.frames-b 1 (memory-order relaxed))
                dn)))
          0)))))

(implement SpanEmitterIface live-sse-span-emitter
  (emit-delta!      %live-sse-emit-delta!)
  (emit-tool-delta! %live-sse-emit-tool!)
  (emit-final!      %live-sse-emit-final!)
  (emit-done!       %live-sse-emit-done!))

(def (make-live-sse-span-emitter-iface (writer : BufferedWriter)
                                       (choice-idx : :fixnum := 0)
                                       (encoder default-live-sse-encoder)
                                       (wire-ring default-live-sse-wire-ring))
  (let ((raw (make-live-sse-span-emitter
               writer (create-lock-free-span-drain 4096) encoder wire-ring choice-idx
               (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values (SpanEmitterIface raw) raw)))

(def (live-sse-emitter-done-count (raw : live-sse-span-emitter)) => :fixnum
  (:- (atomic-fxbox-ref (live-sse-span-emitter-done-b raw) (memory-order acquire)) :fixnum))

(def (live-sse-emitter-flushed-watermark (raw : live-sse-span-emitter)) => :fixnum
  (:- (atomic-fxbox-ref (live-sse-span-emitter-flushed-toks-b raw) (memory-order acquire)) :fixnum))

;; ============================================================================
;; 2. Zero-Alloc String Scanners & 52-Bit Causal Cone Decomposer
;; ============================================================================

(def (%hash-mix52 (acc : :fixnum) (s : :string)) => :fixnum
  (if (fx= (string-length s) 0)
    acc
    (let ((h (fnv32-string s +fnv32-offset+ #x000FFFFFFFFFFFFF)))
      (fxand (fxxor (fx* acc 1315423911) h) #x000FFFFFFFFFFFFF))))

(def (%hash->cone-bit (h : :fixnum) (lo-bit : :fixnum) (span-bits : :fixnum)) => :fixnum
  (if (fx= h 0)
    0
    (fxarithmetic-shift-left 1 (fx+ lo-bit (fxmodulo (fxabs h) span-bits)))))

;; Zero-alloc character-level fence & unified-diff scanner (0 substring allocs).
(def (%scan-code-signals (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0) (fences 0) (diff? #f))
      (if (fx>= i n)
        (values (fxquotient fences 2) diff?)
        (let ((c (string-ref s i)))
          (cond
           ((and (char=? c #\`)
                 (fx<= (fx+ i 3) n)
                 (char=? (string-ref s (fx+ i 1)) #\`)
                 (char=? (string-ref s (fx+ i 2)) #\`))
            (lp (fx+ i 3) (fx+ fences 1) diff?))
           ((and (not diff?)
                 (or (fx= i 0) (char=? (string-ref s (fx- i 1)) #\newline))
                 (fx<= (fx+ i 4) n)
                 (or (and (char=? c #\+) (char=? (string-ref s (fx+ i 1)) #\+)
                          (char=? (string-ref s (fx+ i 2)) #\+) (char=? (string-ref s (fx+ i 3)) #\space))
                     (and (char=? c #\-) (char=? (string-ref s (fx+ i 1)) #\-)
                          (char=? (string-ref s (fx+ i 2)) #\-) (char=? (string-ref s (fx+ i 3)) #\space))
                     (and (char=? c #\@) (char=? (string-ref s (fx+ i 1)) #\@)
                          (char=? (string-ref s (fx+ i 2)) #\space))))
            (lp (fx+ i 3) fences #t))
           (else
            (lp (fx+ i 1) fences diff?))))))))

(def (%msg-content-str m) => :string
  (if (not (hash-table? m))
    ""
    (let ((c (json-get m "content")))
      (cond
       ((string? c) (:- c :string))
       ((list? c)
        (:- (let lp ((xs c) (acc '()))
              (if (null? xs)
                (if (null? acc) "" (apply string-append (reverse acc)))
                (let* ((part (car xs))
                       (txt  (and (hash-table? part) (json-get part "text"))))
                  (lp (cdr xs) (if (string? txt) (cons txt acc) acc)))))
            :string))
       (else "")))))

;; Transparently decompose ANY standard OpenAI request JSON into:
;;   - 4 deterministic causal sub-cone hashes (system+tools, file/code blocks, history, active intent)
;;   - 52-bit DELC-GraphKV cone mask (`bits [0..11]` system/tools, `[12..31]` files/code,
;;     `[32..43]` settled history, `[44..51]` active intent)
;;   - typed `request-signal-summary` for CLOS-MOP regime classification.
(def (decompose-openai-messages-cones obj (prompt-str : :string := "")
                                      (enable-thinking? : :boolean := #f)
                                      (temperature : :flonum := 0.0)
                                      (n-choices : :fixnum := 1))
  (let* ((ht?     (hash-table? obj))
         (msgs    (and ht? (json-get obj "messages")))
         (tools   (and ht? (json-get obj "tools")))
         (rf      (and ht? (json-get obj "response_format")))
         (reg-raw (and ht? (json-get obj "epistemic_regime")))
         (has-tools? (and (list? tools) (pair? tools)))
         (has-rf?    (and (hash-table? rf) #t))
         (exp-cold?  (and (string? reg-raw) (string=? reg-raw "cold_novelty")))
         (sys-h   (if has-tools? (%hash-mix52 17 "tools-active") 0))
         (file-h  0)
         (hist-h  0)
         (int-h   0)
         (fences  0)
         (diff?   #f)
         (mcnt    0)
         (pbytes  (string-length prompt-str))
         (code-chunks-rev '()))
    (if (list? msgs)
      (let* ((total (length msgs)))
        (set! mcnt total)
        (let lp ((xs msgs) (idx 0))
          (when (pair? xs)
            (let* ((m     (car xs))
                   (role  (if (hash-table? m) (or (json-get m "role") "") ""))
                   (txt   (%msg-content-str m))
                   (last? (fx= idx (fx- total 1))))
              (set! pbytes (fx+ pbytes (string-length txt)))
              (let-values (((fc df?) (%scan-code-signals txt)))
                (set! fences (fx+ fences fc))
                (when df? (set! diff? #t))
                (when (or (fx> fc 0) df?)
                  (set! file-h (%hash-mix52 file-h txt))
                  (set! code-chunks-rev (cons txt code-chunks-rev))))
              (cond
               ((and (string? role) (string=? role "system"))
                (set! sys-h (%hash-mix52 sys-h txt)))
               (last?
                (set! int-h (%hash-mix52 int-h txt)))
               (else
                (set! hist-h (%hash-mix52 hist-h txt)))))
            (lp (cdr xs) (fx+ idx 1)))))
      (begin
        (set! mcnt (if (fx> (string-length prompt-str) 0) 1 0))
        (set! int-h (%hash-mix52 0 prompt-str))
        (let-values (((fc df?) (%scan-code-signals prompt-str)))
          (set! fences fc)
          (set! diff? df?)
          (when (or (fx> fc 0) df?)
            (set! file-h (%hash-mix52 0 prompt-str))
            (set! code-chunks-rev (list prompt-str))))))
    (let* ((base-mask (epistemic-extract-cone-mask obj))
           (auto-mask (fxior (%hash->cone-bit sys-h  0 12)
                             (%hash->cone-bit file-h 12 20)
                             (%hash->cone-bit hist-h 32 12)
                             (%hash->cone-bit int-h  44 8)))
           (cone-mask (fxior base-mask auto-mask))
           (safe-temp (if (and (flfinite? temperature) (fl>= temperature 0.0)) temperature 1.0))
           (safe-n    (fxmax 1 n-choices))
           (summary   (make-request-signal-summary
                        has-tools? has-rf? fences diff? enable-thinking?
                        exp-cold? mcnt pbytes safe-temp safe-n)))
      (values summary cone-mask sys-h file-h hist-h int-h (reverse code-chunks-rev)))))

;; ============================================================================
;; 3. `Std.Cache`-Backed Workspace Suffix-Automaton Drafter Cache
;; ============================================================================

(def default-workspace-suffix-cache
  (make-bounded-cache-store 64 policy: LruEvictionPolicy. name: 'workspace-suffix-cache))

(.def (WorkspaceSuffixCacheCollector. self [CacheTelemetryCollector.])
  feature-name:        'workspace-suffix-cache-telemetry
  implementation-name: 'still-slab-backed-workspace-suffix-cache-collector
  zero-ulp-exact?:     #t
  cache-store:         default-workspace-suffix-cache
  metric-prefix:       "workspace_suffix_cache")

(def (%ingest-str-bytes-into-drafter! sd (s : :string) (max-bytes : :fixnum := 4096)) => :void
  (let ((lim (fxmin max-bytes (string-length s))))
    (let lp ((i 0))
      (when (fx< i lim)
        (suffix-drafter-ingest! sd (char->integer (string-ref s i)))
        (lp (fx+ i 1)))))
  (void))

;; Lookup or build a workspace `suffix-drafter` keyed by `(sys-h, file-h)` so
;; multi-turn coding edits reuse unchanged workspace files in O(1)!
;; RT-57a: When BOTH `sys-h == 0` and `file-h == 0`, return an isolated ephemeral
;; drafter without sharing `key = 0` in `default-workspace-suffix-cache`!
(def (workspace-suffix-drafter-for-turn! (sys-h : :fixnum)
                                         (file-h : :fixnum)
                                         (chunks : :list)
                                         (prompt-tokens : :list := '()))
  (let ((populate!
         (lambda (sd)
           (if (pair? prompt-tokens)
             (suffix-drafter-ingest-list! sd prompt-tokens)
             (for-each (lambda (ch)
                         (when (string? ch)
                           (%ingest-str-bytes-into-drafter! sd ch 2048)))
                       chunks))
           sd)))
    ;; Always isolate real BPE token-ID drafters per turn (zero cross-request tail mutation race!).
    (if (or (pair? prompt-tokens) (and (fx= sys-h 0) (fx= file-h 0)))
      (populate! (make-suffix-drafter 2 8 8192))
      (let* ((key (fxior (fxarithmetic-shift-left (fxand sys-h #xFFFFFF) 24)
                         (fxand file-h #xFFFFFF)))
             (now (now-ms))
             (hit (cache-store-lookup! default-workspace-suffix-cache key now)))
        (if (suffix-drafter? hit)
          hit
          (let ((sd (populate! (make-suffix-drafter 2 8 8192))))
            (cache-store-insert! default-workspace-suffix-cache key "workspace-suffix" sd now)
            sd))))))

;; Compile ANY OpenAI request JSON into a complete `turn-span-plan` via CLOS-MOP!
(def (compile-turn-span-plan-from-openai obj
                                         (prompt-str : :string := "")
                                         enable-thinking?: (enable-thinking? : :boolean := #f)
                                         temperature:      (temperature : :flonum := 0.0)
                                         n-choices:        (n-choices : :fixnum := 1)
                                         recurrent-model?: (recurrent? : :boolean := #f)
                                         span-oracle:      (oracle #f)
                                         l2-ranker:        (l2-ranker #f)
                                         engram-table:     (engram-opt #f)
                                         neural-draft-fn:  (neural-opt #f)
                                         prompt-tokens:    (prompt-tokens : :list := '())
                                         encode-text-fn:   (encode-text-fn #f)
                                         engine:           (eng DefaultSpanServingEngine.))
  (let-values (((summary cone-mask sys-h file-h hist-h int-h code-chunks)
                (decompose-openai-messages-cones obj prompt-str enable-thinking? temperature n-choices)))
    (let* ((regime (classify-serving-regime-fast eng summary))
           (cold?  (and (.@ regime cold-bypass?) #t))
           (sd     (if cold?
                     #f
                     (workspace-suffix-drafter-for-turn! sys-h file-h code-chunks prompt-tokens)))
           (_seed  (unless cold? (seed-turn-engram-from-tokens! engram-opt prompt-tokens 860)))
           (_cones (unless cold? (extract-and-register-subturn-cones! obj encode-text-fn sd engram-opt)))
           ;; Pillar B: Auto-compile live zero-DRAM R1 structural oracle (eliminates legacy `noop`!)
           (eff-oracle (or oracle
                           (compile-request-structural-oracle
                             obj encode-text-fn (fx> (request-signal-summary-code-fence-count summary) 0))))
           (tctx   `((cone-mask         . ,cone-mask)
                     (system-cone-hash  . ,sys-h)
                     (file-cone-hash    . ,file-h)
                     (history-cone-hash . ,hist-h)
                     (intent-cone-hash  . ,int-h)
                     (recurrent-model?  . ,recurrent?)
                     (span-oracle       . ,eff-oracle)
                     (suffix-drafter    . ,sd)
                     (engram-table      . ,engram-opt)
                     (neural-draft-fn   . ,neural-opt)
                     (l2-ranker         . ,l2-ranker)
                     (temperature       . ,temperature)))
           (plan   (compile-turn-span-plan eng regime tctx)))
      (unless cold?
        (set-drafter-recurrent-mode! (turn-span-plan-span-drafter plan) recurrent?)
        (prime-drafter-ctx-ring! (turn-span-plan-span-drafter plan) prompt-tokens))
      (values plan summary))))

;; ============================================================================
;; 4. Supervised HTTP Span-First Actor Kernel Singleton & Fast-Path Entrypoint
;; ============================================================================

;; REQ-DELC-66: Lock-free CAS atomic-box supervisor singletons (ZERO mutexes!).
(def (%ensure-atomic-sup! ab live? start-fn stop-fn)
  (let ((cur (atomic-box-ref ab (memory-order acquire))))
    (if (live? cur)
      cur
      (let ((fresh (start-fn)))
        (let ((prev (atomic-box-compare-and-swap! ab cur fresh (memory-order acquire-release))))
          (if (eq? prev cur)
            fresh
            (begin
              (stop-fn fresh)
              (if (live? prev) prev (%ensure-atomic-sup! ab live? start-fn stop-fn)))))))))

(def (%reset-atomic-sup! ab pred? stop-fn (pre-clear-fn #f)) => :void
  (when pre-clear-fn (pre-clear-fn))
  (let ((old (atomic-box-swap! ab #f (memory-order acquire-release))))
    (when (pred? old) (stop-fn old)))
  (void))

(def %http-span-sup (make-atomic-box #f))

(def (default-http-span-kernel-supervisor) => span-kernel-supervisor
  (:- (%ensure-atomic-sup!
        %http-span-sup
        (lambda (x) (and (span-kernel-supervisor? x) (not (span-kernel-supervisor-closed? x))))
        start-span-kernel-supervisor!
        stop-span-kernel-supervisor!)
      span-kernel-supervisor))

(def (reset-default-http-span-kernel-supervisor!) => :void
  (%reset-atomic-sup! %http-span-sup span-kernel-supervisor? stop-span-kernel-supervisor!))
(def (serve-openai-span-turn-actor! (sup : span-kernel-supervisor) (treq : span-turn-request)) => span-turn-receipt
  (serve-span-turn-via-actor! sup treq))

;; Unified zero-config HTTP 5-Tier fast-path entrypoint for `/v1/chat/completions`
;; and `/v1/completions`: compiles the request's 52-bit causal cones & CLOS-MOP
;; regime, bypasses in `<1 us` on `ColdNoveltyRegime.`, serves Tier 0 (L0 Exact)
;; and Tier 1 (Complete Symbolic Fast-Weight) with ZERO actor hops via
;; commit-barrier-protected `LiveSseSpanEmitter`, escalates Tier 2 (Partial
;; Fast-Weight / explicit `hole_template` -> M-Cone hole fill), Tier 3 (Byte-DFA
;; forced-span + suffix drafter), and Tier 4 (progressive `.kbp` bit-plane) when
;; mounted, and returns `(values served? compiled-plan signal-summary)`.
(def (try-serve-openai-span-fast-path! (resp : ResponseHandler)
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (req-id : :string)
                                       (model-name : :string)
                                       (prompt-str : :string)
                                       contract-dig
                                       (temperature : :flonum)
                                       (n-choices : :fixnum)
                                       (contaminated? : :boolean)
                                       (enable-thinking? : :boolean)
                                       (obj #f)
                                       (recurrent? : :boolean := #f)
                                       (dfa-opt #f)
                                       (tok-opt #f)
                                       (vocab-size-opt : :fixnum := 0)
                                       (batched-actuator-opt #f)
                                       (wave-actuator-opt #f)
                                       (kbp-decoder-opt #f)
                                       (decode-piece-fn-opt #f)
                                       (max-tokens : :fixnum := 64)
                                       (stop-seqs : :list := '())
                                       (on-distill-fn #f)
                                       (device-session-opener-opt #f))
  (let* ((dfa-oracle (if (and dfa-opt tok-opt (fx> vocab-size-opt 0))
                       (let-values (((o _r) (make-live-dfa-substrate-oracle-iface
                                              dfa-opt tok-opt vocab-size-opt 0 -1 16 4)))
                         o)
                       #f)))
    (let-values (((plan summary)
                  (compile-turn-span-plan-from-openai
                    obj prompt-str
                    enable-thinking?: enable-thinking?
                    temperature: temperature
                    n-choices: n-choices
                    recurrent-model?: recurrent?
                    span-oracle: dfa-oracle)))
      (if (or (not (fx= n-choices 1))
              contaminated?
              (not (and (flfinite? temperature) (fl= temperature 0.0)))
              (and (turn-span-plan-cold-bypass? plan)
                   (not wave-actuator-opt) (not (procedure? device-session-opener-opt))))
        (begin
          (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 11 1)
          (values #f plan summary))
        (let* ((_armed (ensure-http-live-convergence-armed!))
               (br     (default-epistemic-bridge))
               (csup   (default-http-live-convergence-supervisor))
               (reg    (turn-span-plan-regime-name plan))
               (cmask  (turn-span-plan-cone-mask plan))
               (run-t3!
                 (lambda ()
                   (let ((ok? (if wave-actuator-opt
                                (try-serve-openai-tier3-dfa-span!
                                  resp is-chat? stream? req-id model-name prompt-str
                                  plan (default-http-span-kernel-supervisor) csup
                                  make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                  wave-actuator-opt decode-piece-fn-opt max-tokens 20000000
                                  begin-sse-stream! write-json-response! 0 '(-1) stop-seqs on-distill-fn)
                                (and (device-session-opener-opt
                                       prompt-str
                                       (lambda (raw-sess)
                                         (let* ((dsess (DeviceSpanSessionIface raw-sess)))
                                           (let-values (((bpe-plan _bpe-sum)
                                                         (compile-turn-span-plan-from-openai
                                                           obj prompt-str
                                                           enable-thinking?: enable-thinking?
                                                           temperature: temperature n-choices: n-choices
                                                           recurrent-model?: recurrent? span-oracle: dfa-oracle
                                                           engram-table: (make-engram-table-raw 8192 4 3)
                                                           prompt-tokens: (DeviceSpanSessionIface-prompt-tokens dsess))))
                                             (try-serve-openai-tier3-dfa-span!
                                               resp is-chat? stream? req-id model-name prompt-str
                                               bpe-plan (default-http-span-kernel-supervisor) csup
                                               make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                               (DeviceSpanSessionIface-wave-actuator dsess)
                                               (DeviceSpanSessionIface-decode-piece-fn dsess)
                                               max-tokens 20000000
                                               begin-sse-stream! write-json-response!
                                               (DeviceSpanSessionIface-first-token dsess)
                                               (DeviceSpanSessionIface-eos-ids dsess)
                                               stop-seqs on-distill-fn)))))
                                     #t))))
                     (unless ok? (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 11 1))
                     (values ok? plan summary)))))
          (if (turn-span-plan-cold-bypass? plan)
            ;; Blue-R1 <1 us direct bypass of Tier 0/1/2 straight into unified Span-First Kernel (ZERO Legacy fallback!)
            (run-t3!)
            (let-values (((hit? _status payload _meta)
                          (evaluate-epistemic-http-short-circuit
                            br req-id model-name is-chat? prompt-str contract-dig
                            temperature n-choices contaminated? obj)))
            (if hit?
              ;; Tier 0: Exact L0 Epistemic Short-Circuit (zero actor hop!)
              (let* ((choices (and (hash-table? payload) (json-get payload "choices")))
                     (c0      (and (pair? choices) (car choices)))
                     (msg     (and (hash-table? c0) (json-get c0 "message")))
                     (ans     (or (and (hash-table? msg) (json-get msg "content"))
                                  (and (hash-table? c0) (json-get c0 "text"))
                                  "")))
                (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 0 1)
                (let-values (((toks wm)
                              (emit-openai-direct-response!
                                resp is-chat? stream? req-id model-name ans
                                make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                payload)))
                  (record-http-five-tier-metrics! 0 toks 0 0 20000000 wm #f)
                  (values #t plan summary)))
              ;; Tier 1: Complete Symbolic Fast-Weight (`residual-holes == 0`, zero actor hop!)
              (let* ((fw-hit  (try-match-openai-symbolic-fastweight prompt-str))
                     (fw-ok?  (fastweight-match-result? fw-hit))
                     (fw-rem  (if fw-ok?
                                (fastweight-match-result-residual-holes (:- fw-hit fastweight-match-result))
                                -1)))
                (cond
                 ((and fw-ok? (fx= fw-rem 0))
                  (let ((ans (fastweight-match-result-instantiated-text (:- fw-hit fastweight-match-result))))
                    (telemetry-sink-record-slot! default-live-convergence-telemetry-sink 1 1)
                    (let-values (((toks wm)
                                  (emit-openai-direct-response!
                                    resp is-chat? stream? req-id model-name ans
                                    make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark)))
                      (record-http-five-tier-metrics! 1 toks 0 0 20000000 wm #f)
                      (values #t plan summary))))
                 ;; Tier 2: Partial Symbolic Fast-Weight (`residual-holes > 0`) or explicit `hole_template`
                 ((or (and fw-ok? (fx> fw-rem 0))
                      (and (hash-table? obj) (string? (json-get obj "hole_template"))
                           (fx> (string-length (:- (json-get obj "hole_template") :string)) 0)))
                  (let* ((tpl (if (and fw-ok? (fx> fw-rem 0))
                                (fastweight-match-result-instantiated-text (:- fw-hit fastweight-match-result))
                                (:- (json-get obj "hole_template") :string)))
                         (ok? (cond
                               ((or batched-actuator-opt (not (procedure? device-session-opener-opt)))
                                (try-serve-openai-tier2-mcone!
                                  resp is-chat? stream? req-id model-name prompt-str
                                  reg cmask tpl (default-http-mcone-hole-supervisor) csup
                                  make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                  batched-actuator-opt decode-piece-fn-opt
                                  begin-sse-stream! write-json-response! '(-1) on-distill-fn))
                               (else
                                (and (device-session-opener-opt
                                       prompt-str
                                       (lambda (raw-sess)
                                         (let ((dsess (DeviceSpanSessionIface raw-sess)))
                                           (try-serve-openai-tier2-mcone!
                                             resp is-chat? stream? req-id model-name prompt-str
                                             reg cmask tpl (default-http-mcone-hole-supervisor) csup
                                             make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                             (DeviceSpanSessionIface-batched-actuator dsess)
                                             (DeviceSpanSessionIface-decode-piece-fn dsess)
                                             begin-sse-stream! write-json-response!
                                             (DeviceSpanSessionIface-eos-ids dsess) on-distill-fn))))
                                     #t)))))
                    (unless ok? (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 11 1))
                    (values ok? plan summary)))
                 ;; Tier 3: Live Byte-DFA Forced-Span + Tree-First Suffix/Engram Drafter -> Coalesced Device Wave
                 ((and (or wave-actuator-opt (procedure? device-session-opener-opt))
                       (or dfa-oracle (turn-span-plan-r2-draft-enabled? plan)))
                  (run-t3!))
                 ;; Tier 4: Progressive `.kbp` Bit-Plane Zero-ULP Decoding
                 ((and kbp-decoder-opt batched-actuator-opt)
                  (let ((rcpt (serve-openai-five-tier-http-direct!
                                csup resp is-chat? stream? req-id model-name prompt-str
                                reg cmask 64 #f
                                make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark
                                dfa-oracle (turn-span-plan-span-drafter plan)
                                wave-actuator-opt batched-actuator-opt
                                kbp-decoder-opt decode-piece-fn-opt)))
                    (values (eq? (live-convergence-turn-receipt-status rcpt) 'ok) plan summary)))
                 (else
                  (telemetry-sink-record-slot! default-http-five-tier-telemetry-sink 11 1)
                  (values #f plan summary))))))))))))

;; ============================================================================
;; 5. Supervised HTTP Space-Like M-Cone Hole-Filling Actor Entrypoint
;; ============================================================================

(def %http-mcone-sup (make-atomic-box #f))

(def (default-http-mcone-hole-supervisor) => mcone-hole-supervisor
  (:- (%ensure-atomic-sup!
        %http-mcone-sup
        (lambda (x) (and (mcone-hole-supervisor? x) (not (mcone-hole-supervisor-closed? x))))
        start-mcone-hole-supervisor!
        stop-mcone-hole-supervisor!)
      mcone-hole-supervisor))

(def (reset-default-http-mcone-hole-supervisor!) => :void
  (%reset-atomic-sup! %http-mcone-sup mcone-hole-supervisor? stop-mcone-hole-supervisor!))

;; Compiles an OpenAI request carrying a structured template (or explicit
;; `hole_template`) into a space-like `mcone-hole-dag` via CLOS-MOP!
(def (compile-mcone-hole-dag-from-openai obj (template-override : :string := "")
                                         (dred-epoch : :fixnum := 1)
                                         (engine MConeHoleEngine.))
  (let* ((tpl (cond
               ((fx> (string-length template-override) 0) template-override)
               ((and (hash-table? obj) (string? (json-get obj "hole_template")))
                (:- (json-get obj "hole_template") :string))
               (else ""))))
    (let-values (((summary _cm _sh _fh _hh _ih _cc)
                  (decompose-openai-messages-cones obj tpl #f 0.0 1)))
      (let* ((base-reg (classify-serving-regime-fast engine summary))
             (mcone-reg (if (eq? (.@ base-reg regime-symbol) 'tool-call)
                          MConeToolCallRegime.
                          MConeCodingEditRegime.))
             (dag (decompose-turn-holes
                    engine mcone-reg
                    `((hole-template . ,tpl)
                      (dred-epoch . ,dred-epoch)))))
        (values dag mcone-reg summary)))))

(def (serve-openai-mcone-turn-actor! (sup : mcone-hole-supervisor)
                                     (treq : mcone-turn-request))
  => mcone-turn-receipt
  (serve-mcone-turn-via-actor! sup treq))

;; ============================================================================
;; 6. Supervised HTTP Progressive Bit-Plane & Online Symbolic Fast-Weights
;; ============================================================================

(def %http-fastweight-sup (make-atomic-box #f))

(def (default-http-fastweight-supervisor) => bitplane-fw-kernel-supervisor
  (:- (%ensure-atomic-sup!
        %http-fastweight-sup
        (lambda (x) (and (bitplane-fw-kernel-supervisor? x) (not (bitplane-fw-kernel-supervisor-closed? x))))
        start-bitplane-fw-kernel-supervisor!
        stop-bitplane-fw-kernel-supervisor!)
      bitplane-fw-kernel-supervisor))

(def (reset-default-http-fastweight-supervisor!) => :void
  (%reset-atomic-sup! %http-fastweight-sup bitplane-fw-kernel-supervisor? stop-bitplane-fw-kernel-supervisor!))

(def default-http-bitplane-fw-supervisor default-http-fastweight-supervisor)
(def reset-default-http-bitplane-fw-supervisor! reset-default-http-fastweight-supervisor!)

;; Zero-overhead Lane-A probe: only checks if the HTTP fastweight supervisor is
;; already initialized, guaranteeing zero thread/actor overhead on cold requests.
(def (try-match-openai-symbolic-fastweight (prompt-str : :string)
                                           (regime-sym : :symbol := 'any))
  (let ((cur (atomic-box-ref %http-fastweight-sup (memory-order acquire))))
    (if (and (bitplane-fw-kernel-supervisor? cur) (not (bitplane-fw-kernel-supervisor-closed? cur)))
      (with-catch (lambda (_e) #f)
        (lambda ()
          (bitplane-fw-supervisor-match-fastweight (:- cur bitplane-fw-kernel-supervisor) prompt-str regime-sym)))
      #f)))

(def (serve-openai-fastweight-turn-actor! (sup : bitplane-fw-kernel-supervisor) (treq : bitplane-fw-turn-request)) => bitplane-fw-turn-receipt
  (serve-bitplane-fw-turn-via-actor! sup treq))

(def serve-openai-bitplane-fw-turn-actor! serve-openai-fastweight-turn-actor!)

;; 7. Supervised HTTP 5-Tier Convergence Coordinator & Async Lane-B Bridge
(def %http-live-conv-sup (make-atomic-box #f))

(def (default-http-live-convergence-supervisor) => live-convergence-supervisor
  (:- (%ensure-atomic-sup!
        %http-live-conv-sup
        (lambda (x) (and (live-convergence-supervisor? x) (not (live-convergence-supervisor-closed? x))))
        (lambda ()
          (let* ((br    (default-epistemic-bridge))
                 (sp    (default-http-span-kernel-supervisor))
                 (wf    (default-http-fastweight-supervisor))
                 (fresh (start-live-convergence-supervisor! br sp wf)))
            (register-epistemic-lane-b-observer!
              'http-live-convergence-lane-b
              (lambda (prompt-str final-text cmask s-wep s-pep s-rep obj)
                (let-values (((summary _cm _sh _fh _hh _ih _cc)
                              (decompose-openai-messages-cones obj prompt-str #f 0.0 1)))
                  (let* ((reg     (classify-serving-regime-fast DefaultSpanServingEngine. summary))
                         (reg-sym (:- (.@ reg regime-symbol) :symbol)))
                    (live-convergence-observe-completion-async!
                      fresh reg-sym prompt-str final-text cmask s-wep s-pep s-rep)))))
            fresh))
        stop-live-convergence-supervisor!)
      live-convergence-supervisor))

;; Lazily arms HTTP 5-tier convergence supervisor on first eligible request.
(def (ensure-http-live-convergence-armed!) => :boolean
  (let ((cur (atomic-box-ref %http-live-conv-sup (memory-order acquire))))
    (unless (and (live-convergence-supervisor? cur)
                 (not (live-convergence-supervisor-closed? cur)))
      (default-http-live-convergence-supervisor))
    #t))

;; REQ-DELC-66: Lock-free observer unregister + atomic swap BEFORE off-lock stop.
(def (reset-default-http-live-convergence-supervisor!) => :void
  (%reset-atomic-sup!
    %http-live-conv-sup
    live-convergence-supervisor? stop-live-convergence-supervisor!
    (lambda () (unregister-epistemic-lane-b-observer! 'http-live-convergence-lane-b))))
(def (serve-openai-live-convergence-turn! (sup : live-convergence-supervisor)
                                          (treq : live-convergence-turn-request)) => live-convergence-turn-receipt
  (serve-live-convergence-turn! sup treq))

(def (try-serve-openai-zero-gpu-under-pressure! (req : Request)
                                                (resp : ResponseHandler)
                                                (is-chat? : :boolean)
                                                (model-name : :string)
                                                (parsed-obj #f)) => :boolean
  (let ((obj (if (hash-table? parsed-obj)
               parsed-obj
               (with-catch (lambda (_e) #f) (lambda () (read-request-json req))))))
    (and (hash-table? obj)
         (serve-openai-zero-gpu-under-pressure-core!
           obj resp is-chat? model-name try-match-openai-symbolic-fastweight
           make-live-sse-span-emitter-iface live-sse-emitter-flushed-watermark))))
