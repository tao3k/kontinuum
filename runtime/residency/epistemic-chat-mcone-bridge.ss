;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO + CLOS-MOP Zero-Prompt Algebraic Schema `M-Cone` Chat Session Bridge
;;; (`runtime/residency/epistemic-chat-mcone-bridge.ss`).
;;;
;;; Composes `EpistemicChatSession.`, `JsonSchemaMconeCompiler.`,
;;; `PooReactiveSchemaCompiler.`, and `MconeLiveSubgoalEngine.` (which itself
;;; extends `CausalIRKernel.` & `IndependentPCCVerifier.` from
;;; `reasoning/temporal-causality`) via native `:clan/poo/object` multiple-prototype
;;; precedence lists + `Std.Contracts` CLOS-MOP.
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
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-mcone-live-engine
        :tao3k/kontinuum/runtime/decode/features/structural-grammar/thought-graph-schema-mcone-compiler
        "epistemic-chat-session.ss")

(export
  epistemic-chat-execute-schema-mcone-turn!
  EpistemicChatMconeSession.
  EpistemicChatPooReactiveMconeSession.)

;; Execute a single-request (`K = 1`) structured schema turn directly through any
;; `StructuralConeCompiler.` prototype (`JsonSchemaMconeCompiler.`, `PooReactiveSchemaCompiler.`,
;; or user-extended POO subclass) -> `Temporal Causality` PCC -> GPU `is_tree = 2` `M-Cone`!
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
           (%tenc (jacobi-metal-driver-tenc d.jdrv))
           (vsz   (model-session-vocab-size d.sess))
           (%eos  (filter (lambda (id)
                            (not (and (fx>= id 0) (fx< id vsz)
                                      (string=? (model-session-decode-tokens->string d.sess (list id)) "\""))))
                          (model-session-eos-ids d.sess)))
           (%b1b  (entropy-tree-governor-b1-bytes
                    (epistemic-wave-session-entropy-gov d.wave-sess)))
           (%rp   raw-prompt)
           (%sp   spec)
           (%mgh  max-gen-per-hole)
           (%bcf  boundary-check-fn)
           (%mcr  max-cegar-rewinds)
           (%ml   max-lanes)
           (%rtps serial-b1-ref-tps))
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
            serial-b1-ref-tps: %rtps)))))

(.def (EpistemicChatMconeSession. @ [EpistemicChatSession. JsonSchemaMconeCompiler. MconeLiveSubgoalEngine.])
  feature-name:               'epistemic-chat-schema-temporal-causality-mcone-session
  implementation-name:        'poo-mop-zero-prompt-json-schema-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(.def (EpistemicChatPooReactiveMconeSession. @ [EpistemicChatSession. PooReactiveSchemaCompiler. MconeLiveSubgoalEngine.])
  feature-name:               'epistemic-chat-reactive-poo-schema-mcone-session
  implementation-name:        'poo-slot-observation-reactive-mcone-chat-session
  zero-ulp-exact?:            #t
  prompt-injected?:           #f
  execute-schema-mcone-turn!: epistemic-chat-execute-schema-mcone-turn!)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype EpistemicChatMconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-zero-prompt-schema-mcone))

    (.defmethod (engine-capabilities (e (prototype EpistemicChatPooReactiveMconeSession.)))
      (qualifier policy-append)
      '(epistemic-chat-reactive-slot-observed-mcone))))
