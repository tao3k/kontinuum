;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   EpistemicAnnihilationConfigDomain
;;;
;;; Canonical L1 `json-proto` Four-Dimensional Epistemic Annihilation,
;;; Persistent CPS FFN, Phase-Split MIMO, Idempotent Canonical Quotient &
;;; Bounded Trace-JIT Dynamic Configuration Domain (`epistemic-annihilation:`
;;; in `Profiles.Config`).
;;;
;;; Governs opt-in decode annihilation strategies strictly through Kontinuum's
;;; unified declarative configuration interface and coupled cross-domain
;;; obligations (`epistemic-annihilation x tile-catalog`, Lean 4 Theorems
;;; 56-58) with zero hardcoded constants, cold-slot SRAM immutability, and
;;; fail-closed formal safety invariants.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutex, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "types.ss")

(export
  (struct-out epistemic-annihilation-desc)
  EpistemicAnnihilationContract
  epistemic-annihilation-proto->desc
  EpistemicAnnihilationJson
  EpistemicAnnihilationProfile.
  validate-epistemic-annihilation-proto!
  EpistemicAnnihilationConfigDomain.)

(define-proto-struct
  (epistemic-annihilation-desc
   EpistemicAnnihilationContract
   %epistemic-annihilation-proto->desc-raw
   tao3k/kontinuum#epistemic-annihilation-desc)
  ((profile-id                       :symbol  ProtoSymbol  'epistemic-annihilation-default)
   ;; Dimension I: Directed-Affine Super-Block Annihilation (`0-ULP`)
   (super32-enabled                  :boolean ProtoBool    #f)
   (super32-base-cutoff-milli        :fixnum  ProtoInteger 18020)
   ;; Cold hardware allocation boundary (`hot-swappable? = #f`)
   (super32-envelope-capacity-blocks :fixnum  ProtoInteger 512)
   ;; Dimension II: Persistent CPS FFN Megakernel
   (cps-ffn-enabled                  :boolean ProtoBool    #f)
   ;; Cold hardware SRAM boundary (`hot-swappable? = #f`; coupled <= tile-catalog.max-sram-ceiling-bytes)
   (cps-sram-budget-bytes            :fixnum  ProtoInteger 24576)
   ;; Dimension III: Phase-Split Masked MIMO Wave Coalescing
   (mimo-enabled                     :boolean ProtoBool    #f)
   (mimo-max-coalesced-streams       :fixnum  ProtoInteger 8)
   (mimo-freeze-eos-slots            :boolean ProtoBool    #t)
   ;; Dimension IV-A: Idempotent Canonical Quotient Verifier (`off | whitespace-punct | strict-alnum`)
   (quotient-policy                  :symbol  ProtoSymbol  'off)
   (quotient-kl-limit-milli          :fixnum  ProtoInteger 50)
   ;; Dimension IV-B: Bounded LRU / Distinct-Session Epistemic Trace-JIT
   (trace-jit-enabled                :boolean ProtoBool    #f)
   (trace-jit-anchor-window          :fixnum  ProtoInteger 6)
   (trace-jit-min-distinct-sessions  :fixnum  ProtoInteger 2)
   (trace-jit-max-entries            :fixnum  ProtoInteger 512)
   (trace-jit-max-candidates         :fixnum  ProtoInteger 1024)
   ;; Fail-closed formal safety invariants (MUST remain `#t`)
   (require-zero-ulp-annihilation    :boolean ProtoBool    #t)
   (require-idempotent-quotient      :boolean ProtoBool    #t)))

(def (%valid-quotient-policy-sym? sym) => :boolean
  (and (symbol? sym)
       (or (eq? sym 'off)
           (eq? sym 'whitespace-punct)
           (eq? sym 'strict-alnum))))

(def (validate-epistemic-annihilation-proto! proto)
  (let ((s32-en   (.@ proto super32-enabled))
        (s32-cut  (.@ proto super32-base-cutoff-milli))
        (s32-cap  (.@ proto super32-envelope-capacity-blocks))
        (cps-en   (.@ proto cps-ffn-enabled))
        (cps-sram (.@ proto cps-sram-budget-bytes))
        (mimo-en  (.@ proto mimo-enabled))
        (mimo-k   (.@ proto mimo-max-coalesced-streams))
        (mimo-frz (.@ proto mimo-freeze-eos-slots))
        (q-pol    (.@ proto quotient-policy))
        (q-kl     (.@ proto quotient-kl-limit-milli))
        (tj-en    (.@ proto trace-jit-enabled))
        (tj-aw    (.@ proto trace-jit-anchor-window))
        (tj-sess  (.@ proto trace-jit-min-distinct-sessions))
        (tj-ent   (.@ proto trace-jit-max-entries))
        (tj-cand  (.@ proto trace-jit-max-candidates))
        (req-0ulp (.@ proto require-zero-ulp-annihilation))
        (req-idem (.@ proto require-idempotent-quotient)))
    (unless (boolean? s32-en)
      (error "EpistemicAnnihilation: super32-enabled must be boolean" s32-en))
    (unless (and (fixnum? s32-cut) (fx>= s32-cut 18020) (fx<= s32-cut 60000))
      (error "EpistemicAnnihilation: super32-base-cutoff-milli violates [18020, 60000] directed-affine 0-ULP floor" s32-cut))
    (unless (and (fixnum? s32-cap) (fx>= s32-cap 32) (fx<= s32-cap 16384))
      (error "EpistemicAnnihilation: super32-envelope-capacity-blocks violates [32, 16384]" s32-cap))
    (unless (boolean? cps-en)
      (error "EpistemicAnnihilation: cps-ffn-enabled must be boolean" cps-en))
    (unless (and (fixnum? cps-sram) (fx>= cps-sram 8192) (fx<= cps-sram 65536))
      (error "EpistemicAnnihilation: cps-sram-budget-bytes violates [8192, 65536] SRAM bound" cps-sram))
    (unless (boolean? mimo-en)
      (error "EpistemicAnnihilation: mimo-enabled must be boolean" mimo-en))
    (unless (and (fixnum? mimo-k) (fx>= mimo-k 1) (fx<= mimo-k 32))
      (error "EpistemicAnnihilation: mimo-max-coalesced-streams violates [1, 32] bound" mimo-k))
    (unless (eq? mimo-frz #t)
      (error "EpistemicAnnihilation: mimo-freeze-eos-slots must remain #t to prevent post-EOS KV/GDN clobber" mimo-frz))
    (unless (%valid-quotient-policy-sym? q-pol)
      (error "EpistemicAnnihilation: quotient-policy must be off|whitespace-punct|strict-alnum" q-pol))
    (unless (and (fixnum? q-kl) (fx>= q-kl 0) (fx<= q-kl 250))
      (error "EpistemicAnnihilation: quotient-kl-limit-milli violates [0, 250] KL safety envelope" q-kl))
    (unless (boolean? tj-en)
      (error "EpistemicAnnihilation: trace-jit-enabled must be boolean" tj-en))
    (unless (and (fixnum? tj-aw) (fx>= tj-aw 4) (fx<= tj-aw 16))
      (error "EpistemicAnnihilation: trace-jit-anchor-window violates [4, 16]" tj-aw))
    (unless (and (fixnum? tj-sess) (fx>= tj-sess 2) (fx<= tj-sess 64))
      (error "EpistemicAnnihilation: trace-jit-min-distinct-sessions violates [2, 64] cross-session k-anonymity bound" tj-sess))
    (unless (and (fixnum? tj-ent) (fx>= tj-ent 16) (fx<= tj-ent 4096))
      (error "EpistemicAnnihilation: trace-jit-max-entries violates [16, 4096] bounded LRU ceiling" tj-ent))
    (unless (and (fixnum? tj-cand) (fx>= tj-cand 16) (fx<= tj-cand 4096))
      (error "EpistemicAnnihilation: trace-jit-max-candidates violates [16, 4096] bounded candidate ceiling" tj-cand))
    (unless (eq? req-0ulp #t)
      (error "EpistemicAnnihilation: require-zero-ulp-annihilation must remain #t" req-0ulp))
    (unless (eq? req-idem #t)
      (error "EpistemicAnnihilation: require-idempotent-quotient must remain #t" req-idem))
    proto))

(def (epistemic-annihilation-proto->desc p) => epistemic-annihilation-desc
  (validate-epistemic-annihilation-proto! p)
  (%epistemic-annihilation-proto->desc-raw p))

(def EpistemicAnnihilationJson
  (json-proto EpistemicAnnihilationContract
              "../inference/specs/epistemic-annihilation-default.json"))

(.def (EpistemicAnnihilationProfile. self [EpistemicAnnihilationJson])
  .to-desc: (lambda () (epistemic-annihilation-proto->desc self))
  .to-json: (lambda () (proto->json-hash EpistemicAnnihilationContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (EpistemicAnnihilationConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'epistemic-annihilation
  schema-version: 1
  contract:       EpistemicAnnihilationContract
  base-proto:     EpistemicAnnihilationProfile.
  validator:      epistemic-annihilation-proto->desc
  cold-slots:     '(cps-sram-budget-bytes super32-envelope-capacity-blocks)
  slot-aliases:   (list (cons 'super32-cutoff-milli
                              (cons 'super32-base-cutoff-milli #f))
                        (cons 'mimo-max-streams
                              (cons 'mimo-max-coalesced-streams #f))
                        (cons 'trace-jit-k-anon
                              (cons 'trace-jit-min-distinct-sessions #f)))
  retired-slots:  (list (cons 'naive-fixed-cutoff-skip
                              (cons "Removed: naive fixed cutoff without directed-affine floor and dynamic block-count margin violates 0-ULP annihilation"
                                    'super32-base-cutoff-milli))
                        (cons 'unkeyed-trace-gossip-direct-active
                              (cons "Removed: remote trace gossip requires distinct-session k-anonymity and local conflict shielding"
                                    'trace-jit-min-distinct-sessions))
                        (cons 'non-idempotent-quotient-shortcircuit
                              (cons "Removed: quotient admission must enforce idempotence and KL bound to preserve Byzantine hash convergence"
                                    'require-idempotent-quotient))))
