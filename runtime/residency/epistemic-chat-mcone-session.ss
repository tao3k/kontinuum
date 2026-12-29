;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO + CLOS-MOP Zero-Prompt Algebraic Schema, Tool-Call, ANTLR4 Product &
;;; Live Streaming Natural-Prose `M-Cone` Chat Session Bridge
;;; (`runtime/residency/epistemic-chat-mcone-session.ss`).
;;;
;;; Composes `EpistemicChatSession.` with `JsonSchemaMconeCompiler.`,
;;; `PooReactiveSchemaCompiler.`, `ToolCallMconeCompiler.`,
;;; `Antlr4ProductMconeCompiler.`, `StreamingNaturalForkCompiler.`, and
;;; `MconeSubgoalEngine.` (which extends `CausalIRKernel.` &
;;; `IndependentPCCVerifier.` from `reasoning/temporal-causality`) via native
;;; `:clan/poo/object` multiple-prototype precedence lists + `Std.Contracts` CLOS-MOP.
;;;
;;; Strictly pure Gerbil Scheme + native POO: ZERO C/FFI, ZERO `defstruct`,
;;; ZERO `server/`, ZERO `Any`.

(import (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-schema-mcone-compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-cone-frontends
        "cross-turn-cartridge.ss"
        "epistemic-chat-session.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  epistemic-chat-execute-schema-mcone-turn!
  epistemic-chat-execute-natural-prose-turn!
  EpistemicChatMconeSession.
  EpistemicChatPooReactiveMconeSession.
  EpistemicChatToolMconeSession.
  EpistemicChatAntlr4MconeSession.
  EpistemicChatNaturalForkSession.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%filtered-eos-ids sess) => :list
  (let ((vsz (model-session-vocab-size sess)))
    (filter (lambda (id)
              (not (and (fx>= id 0) (fx< id vsz)
                        (string=? (model-session-decode-tokens->string sess (list id)) "\""))))
            (model-session-eos-ids sess))))

;; Execute a single-request (`K = 1`) structured schema / tool-call / ANTLR4 product turn
;; directly through ANY `StructuralConeCompiler.` prototype -> `Temporal Causality` PCC
;; -> GPU `is_tree = 2` `M-Cone`!
(def (epistemic-chat-execute-schema-mcone-turn!
       (drv : epistemic-chat-driver)
       (raw-prompt : :string)
       spec
       compiler:          (compiler JsonSchemaMconeCompiler.)
       max-gen-per-hole:  (max-gen-per-hole : :fixnum := 48)
       boundary-check-fn: (boundary-check-fn #f)
       max-cegar-rewinds: (max-cegar-rewinds : :fixnum := 2)
       max-lanes:         (max-lanes : :fixnum := 0)
       serial-b1-ref-tps: (serial-b1-ref-tps : :flonum := 50.0))
  (using (d drv :- epistemic-chat-driver)
    (let* ((%prog (model-session-graph d.sess))
           (%tenc (jacobi-device-driver-tenc d.jdrv))
           (%eos  (%filtered-eos-ids d.sess))
           (%b1b  (entropy-tree-governor-b1-bytes
                    (epistemic-wave-session-entropy-gov d.wave-sess)))
           (%rp   raw-prompt)
           (%sp   spec)
           (%mgh  max-gen-per-hole)
           (%bcf  boundary-check-fn)
           (%mcr  max-cegar-rewinds)
           (%ml   max-lanes)
           (%rtps serial-b1-ref-tps))
      (epistemic-chat-invalidate-after-mcone! d)
      (dynamic-wind
        void
        (lambda ()
          (cone-execute-request!
            compiler
            (.o prog:              %prog
                tenc:              %tenc
                raw-prompt:        %rp
                spec:              %sp
                encode-fn:         (lambda (s) (model-session-encode-text d.sess s))
                decode-fn:         (lambda (ts) (model-session-decode-tokens->string d.sess ts))
                run-fallback-fn:   (lambda (rp sch mt)
                                     (epistemic-chat-reset! drv)
                                     (when (string? sch)
                                       (epistemic-chat-attach-json-schema! drv 'schema_b1_fallback sch #t 'object))
                                     (epistemic-chat-begin-turn! drv rp)
                                     (let-values (((txt ids ms nan) (epistemic-chat-generate-turn! drv mt)))
                                       (epistemic-chat-clear-grammar! drv)
                                       (values txt (length ids) ms nan)))
                max-gen-per-hole:  %mgh
                boundary-check-fn: %bcf
                max-cegar-rewinds: %mcr
                max-lanes:         %ml
                eos-ids:           %eos
                b1-bytes:          %b1b
                serial-b1-ref-tps: %rtps
                gdn-pool-opt:      d.mimo-gdn-pool)))
        (lambda ()
          (epistemic-chat-invalidate-after-mcone! d))))))

;; Execute a LIVE `K = 1` UNCONSTRAINED natural-prose turn with ZERO prompt rewriting
;; and ZERO schema! Streams unmodified `raw-prompt` at exact `B = 1` via `pb-session-step!`
;; and forks LIVE into GPU `is_tree = 2` `M-Cone` if `W >= 2` user-enumerated items OR
;; natural model-emitted headings emerge (`Lean Theorem 43` + `[RED-NEG 42]`), preserving
;; 100% bit-identical `B = 1` prose on single-paragraph answers!
(def (epistemic-chat-execute-natural-prose-turn!
       (drv : epistemic-chat-driver)
       (raw-prompt : :string)
       compiler:          (compiler StreamingNaturalForkCompiler.)
       max-tokens:        (max-tokens : :fixnum := 256)
       max-gen-per-hole:  (max-gen-per-hole : :fixnum := 56)
       max-lanes:         (max-lanes : :fixnum := 0)
       enable-thinking?:  (enable-thinking? : :boolean := #f)
       serial-b1-ref-tps: (serial-b1-ref-tps : :flonum := 50.0))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (model-session-graph d.sess))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (eos  (%filtered-eos-ids d.sess))
           (b1b  (entropy-tree-governor-b1-bytes
                   (epistemic-wave-session-entropy-gov d.wave-sess)))
           (probe-fn
             (lambda (rp max-probe obs-ready?)
               (epistemic-chat-reset! drv)
               (epistemic-chat-clear-grammar! drv)
               (when (trace-jit-wave-bridge? d.trace-jit)
                 (trace-jit-bridge-set-eos-ids! (:- d.trace-jit trace-jit-wave-bridge) eos))
               (epistemic-chat-begin-turn! drv (string-append "\x01;user\x02;" rp) enable-thinking?)
               (let ((t0 (%now-ms))
                     (acc d.out-acc-buf)
                     (ctmp (make-s32vector 65 0)))
                 (let lp ((em '()) (n-em 0) (nan-c 0))
                   (if (fx>= n-em max-tokens)
                     (let* ((ids (reverse em))
                            (txt (model-session-decode-tokens->string d.sess ids))
                            (ms  (flmax 0.01 (fl- (%now-ms) t0))))
                       (values #f "" 0 0.0 txt n-em ms nan-c))
                     (let ((cur d.cur-tok))
                       (let-values (((n-acc nanf _reg)
                                     (pb-session-step! d.wave-sess cur acc (fx- max-tokens n-em))))
                         (if (or (fx<= n-acc 0) (fx> nanf 0))
                           (let* ((ids (reverse em))
                                  (txt (model-session-decode-tokens->string d.sess ids))
                                  (ms  (flmax 0.01 (fl- (%now-ms) t0))))
                             (values #f "" 0 0.0 txt n-em ms (fx+ nan-c (fxmax 1 nanf))))
                           (begin
                             ;; Maintain exact `|live-toks| == gpu-prog-pos` (`Lean Theorem 49`)!
                             (s32vector-set! ctmp 0 cur)
                             (do ((j 0 (fx+ j 1))) ((fx>= j (fx- n-acc 1)))
                               (s32vector-set! ctmp (fx+ j 1) (s32vector-ref acc j)))
                             (cross-turn-record-committed-span! d.cartridge ctmp 0 n-acc)
                             (set! d.cur-tok (s32vector-ref acc (fx- n-acc 1)))
                             (let scan ((i 0) (cur-em em) (cnt n-em) (hit-eos? #f))
                               (cond
                                 (hit-eos?
                                  (let* ((ids (reverse cur-em))
                                         (txt (model-session-decode-tokens->string d.sess ids))
                                         (ms  (flmax 0.01 (fl- (%now-ms) t0))))
                                    (values #f "" 0 0.0 txt cnt ms nan-c)))
                                 ((fx>= i n-acc)
                                  (let* ((ids   (reverse cur-em))
                                         (chunk (model-session-decode-tokens->string
                                                  d.sess
                                                  (let mk ((j 0) (cs '()))
                                                    (if (fx>= j n-acc) (reverse cs)
                                                      (mk (fx+ j 1) (cons (s32vector-ref acc j) cs))))))
                                         (has-nl? (let ck ((k 0))
                                                    (and (fx< k (string-length chunk))
                                                         (or (char=? (string-ref chunk k) #\newline)
                                                             (ck (fx+ k 1)))))))
                                    ;; Check reactive stream observer ONLY on newline boundaries (`< 0.01 ms`)!
                                    (if (and has-nl? (fx> max-probe 0) (fx<= cnt max-probe))
                                      (let ((cur-txt (model-session-decode-tokens->string d.sess ids)))
                                        (if (obs-ready? cur-txt)
                                          (let ((ms (flmax 0.01 (fl- (%now-ms) t0))))
                                            (values #t cur-txt cnt ms "" 0 0.0 nan-c))
                                          (lp cur-em cnt nan-c)))
                                      (lp cur-em cnt nan-c))))
                                 (else
                                  (let ((tk (s32vector-ref acc i)))
                                    (if (memv tk eos)
                                      (scan n-acc cur-em cnt #t)
                                      (scan (fx+ i 1) (cons tk cur-em) (fx+ cnt 1) #f)))))))))))))))
           ;; Commit single frontier token `d.cur-tok` into live GPU KV/GDN (`run-lmhead = 0`,
           ;; `advance-pos = 1`, `0` re-prefill tokens!) so `M-Cone` lanes immediately reuse
           ;; the ALREADY-MATERIALIZED `[0 .. pos)` root state (`Lean Theorems 47 & 49`).
           (commit-live-root-fn
             (lambda ()
               (if (fx> (epistemic-wave-session-pending-r1-len d.wave-sess) 0)
                 (values #f 0)
                 (let* ((nops (gpu-prog-op-count prog))
                        (pos0 (gpu-prog-pos prog))
                        (v1   (make-s32vector 1 d.cur-tok))
                        (m4   (make-u32vector 4 0))
                        (rc0  (gpu-prog-begin-wave! prog v1 1 0 #f))
                        (tk   (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 nops 1 pos0 0 0) -1)))
                   (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                   (gpu-prog-release-tickets! prog)
                   (let* ((rc2 (if (fx>= tk 0) (gpu-prog-end-wave! prog 1 0 1 #f m4) -1))
                          (nf  (if (fx= rc2 0) (u32vector-ref m4 0) 1)))
                     (if (and (fx= rc2 0) (fx= nf 0))
                       (begin
                         (cross-turn-record-committed-span! d.cartridge v1 0 1)
                         (values (gpu-prog-pos prog) 0))
                       (values #f (fxmax 1 nf)))))))))
      (dynamic-wind
        void
        (lambda ()
          (execute-streaming-natural-fork!
            prog tenc raw-prompt
            (lambda (s) (model-session-encode-text d.sess s))
            (lambda (ts) (model-session-decode-tokens->string d.sess ts))
            probe-fn
            compiler:            compiler
            max-gen-per-hole:    max-gen-per-hole
            max-lanes:           max-lanes
            eos-ids:             eos
            b1-bytes:            b1b
            serial-b1-ref-tps:   serial-b1-ref-tps
            live-root-commit-fn: commit-live-root-fn
            pending-dirty-fn:    (lambda () (fx> (epistemic-wave-session-pending-r1-len d.wave-sess) 0))
            gdn-pool-opt:        d.mimo-gdn-pool))
        (lambda ()
          (epistemic-chat-invalidate-after-mcone! d))))))

(.def (EpistemicChatMconeSession. @ [EpistemicChatSession. JsonSchemaMconeCompiler. MconeSubgoalEngine.])
  feature-name:               'epistemic-chat-schema-temporal-causality-mcone-session
  implementation-name:        'poo-mop-zero-prompt-json-schema-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(.def (EpistemicChatPooReactiveMconeSession. @ [EpistemicChatSession. PooReactiveSchemaCompiler. MconeSubgoalEngine.])
  feature-name:               'epistemic-chat-reactive-poo-schema-mcone-session
  implementation-name:        'poo-slot-observation-reactive-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(.def (EpistemicChatToolMconeSession. @ [EpistemicChatSession. ToolCallMconeCompiler. MconeSubgoalEngine.])
  feature-name:               'epistemic-chat-parallel-tool-call-mcone-session
  implementation-name:        'poo-mop-zero-prompt-tool-call-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(.def (EpistemicChatAntlr4MconeSession. @ [EpistemicChatSession. Antlr4ProductMconeCompiler. MconeSubgoalEngine.])
  feature-name:               'epistemic-chat-antlr4-product-mcone-session
  implementation-name:        'gerbil-parser-antlr4-product-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(.def (EpistemicChatNaturalForkSession. @ [EpistemicChatSession. StreamingNaturalForkCompiler. MconeSubgoalEngine.])
  feature-name:                'epistemic-chat-streaming-natural-prose-fork-session
  implementation-name:         'poo-mop-zero-prompt-streaming-natural-fork-chat-session
  zero-ulp-exact?:             #t
  prompt-injected?:            #f
  execute-natural-prose-turn!: epistemic-chat-execute-natural-prose-turn!)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype EpistemicChatMconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-zero-prompt-schema-mcone))

    (.defmethod (engine-capabilities (e (prototype EpistemicChatPooReactiveMconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-reactive-slot-observed-mcone))

    (.defmethod (engine-capabilities (e (prototype EpistemicChatToolMconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-zero-prompt-tool-call-mcone))

    (.defmethod (engine-capabilities (e (prototype EpistemicChatAntlr4MconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-gerbil-parser-antlr4-product-mcone))

    (.defmethod (engine-capabilities (e (prototype EpistemicChatNaturalForkSession.)))
      (qualifier policy-append)
      '(epistemic-chat-live-streaming-natural-prose-fork))))
