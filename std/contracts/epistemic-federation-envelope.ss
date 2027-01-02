;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Cross-Architecture Two-Sort Byzantine Epistemic Federation
;;; Wire-Envelope POO Algebra (`std/contracts/epistemic-federation-envelope.ss`).
;;;
;;; Bound 1-to-1 with RFC-0010 (`01.10`), `48.02` (`32 MiB` 4-bucket staging ring),
;;; and `dev/proofs/lean/FabricBackends/HeterogeneousEpistemicEnvelopeAndReanchorSafety.lean`:
;;;   1. `EpistemicEnvelopeContractMixin.` enforcing the exact `64-byte` header
;;;      budget across `48.02` staging buckets (`4 KiB`, `64 KiB`, `1 MiB`, `8 MiB`).
;;;   2. Two-Sort Algebraic Firewall:
;;;        - `'universal` (`E_univ`): canonical UTF-8 / `ThoughtGraphAST` / `ASCENT` /
;;;          `L0` byte-DFA cartridges, invariant across arbitrary `(d, |V|)` while
;;;          rejecting cross-vocabulary raw token IDs or KV tensors fail-closed.
;;;        - `'isomorphic` (`E_iso`): `Sigma_c^(4)` hot cut takeover strictly locked
;;;          to identical `weight-merkle` and `layout-digest`.
;;;   3. Zero-Trust Two-Tier Receiver Verification (`0%` forgery acceptance +
;;;      `0%` honest cross-silicon false slashing) & Ping-Pong `SIGKILL` takeover.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`,
;;; and ZERO ASCII digits in exported `Std.Contracts` symbols.

(import (only-in :clan/poo/object .def .o .@ .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Symbol List element?)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss")

(export
  EpistemicEnvelopeContract
  EpistemicEnvelopeContractMixin.
  staging-bucket-capacity-bytes
  two-sort-envelope-structural-admissible?
  zero-trust-envelope-verify-verdict
  ping-pong-takeover-next-slot
  ping-pong-takeover-next-generation)

(declare (block) (standard-bindings) (extended-bindings))

(define-type EpistemicEnvelopeContract
  (.mix (Record envelope-sorts:        [(List Symbol)]
                envelope-header-bytes: [PositiveInt]
                tau-cert-mnats-cap:    [PositiveInt]
                default-eps-hw-milli:  [PositiveInt]
                ping-pong-slots:       [PositiveInt]
                full-obligation-mask:  [PositiveInt]
                universal-sort-bit:    [PositiveInt])
        EngineProtocolContract))

(.def (EpistemicEnvelopeContractMixin. self [ContractProtocolMixin.])
  feature-name:          'cross-architecture-epistemic-federation-envelope
  implementation-name:   'edvm-two-sort-byzantine-staging-ring-protocol
  zero-ulp-exact?:       #t
  envelope-sorts:        '(universal isomorphic)
  envelope-header-bytes: 64
  tau-cert-mnats-cap:    105
  default-eps-hw-milli:  15
  ping-pong-slots:       2
  full-obligation-mask:  #b1111
  universal-sort-bit:    #b0001
  obligation-dep-masks:  '(#b0001 #b0010 #b0100 #b1000))

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EpistemicEnvelopeContractMixin.)) _ctx)
      (qualifier (contract-and))
      (and (element? EpistemicEnvelopeContract m)
           (fx= (:- (.@ m envelope-header-bytes) :fixnum) 64)
           (fx= (:- (.@ m ping-pong-slots) :fixnum) 2)
           (fx<= (:- (.@ m tau-cert-mnats-cap) :fixnum) 105)
           (equal? (.@ m envelope-sorts) '(universal isomorphic))))

    (.defmethod (engine-capabilities (m (prototype EpistemicEnvelopeContractMixin.)))
      (qualifier (policy-append))
      '(two-sort-epistemic-wire-envelope
        model-and-vocab-agnostic-universal-cartridge
        weight-merkle-locked-isomorphic-takeover
        zero-trust-two-tier-margin-reanchor
        lossy-uc-ip-escape-compatible))))

;; `48.02` four-bucket payload capacities: `0 -> 4 KiB`, `1 -> 64 KiB`,
;; `2 -> 1 MiB`, `3 -> 8 MiB`. Returns `0` for out-of-range bucket indices.
(def (staging-bucket-capacity-bytes (bucket-idx : :fixnum)) => :fixnum
  (cond
    ((fx= bucket-idx 0) 4096)
    ((fx= bucket-idx 1) 65536)
    ((fx= bucket-idx 2) 1048576)
    ((fx= bucket-idx 3) 8388608)
    (else 0)))

;; `encoding` is `'canonical-utf8-ast-proof`, `'raw-token-or-kv`, or `'quaternary-cut-slab`.
(def (two-sort-envelope-structural-admissible?
       (envelope-sort : :symbol)
       (bucket-idx : :fixnum)
       (encoding : :symbol)
       (payload-bytes : :fixnum)
       (mac-valid? : :boolean)
       (claimed-risk-lcb-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (sender-vocab-id : :integer)
       (local-vocab-id : :integer)
       (sender-weight-merkle : :integer)
       (local-weight-merkle : :integer)
       (sender-layout-digest : :integer)
       (local-layout-digest : :integer)) => :boolean
  (let ((cap (staging-bucket-capacity-bytes bucket-idx)))
    (and mac-valid?
         (fx> cap 64)
         (fx>= payload-bytes 0)
         (fx<= (fx+ payload-bytes 64) cap)
         (fx>= claimed-risk-lcb-mnats 0)
         (fx<= claimed-risk-lcb-mnats tau-cert-mnats)
         (cond
           ((eq? envelope-sort 'universal)
            (or (eq? encoding 'canonical-utf8-ast-proof)
                (and (eq? encoding 'raw-token-or-kv)
                     (= sender-vocab-id local-vocab-id))))
           ((eq? envelope-sort 'isomorphic)
            (and (eq? encoding 'quaternary-cut-slab)
                 (= sender-weight-merkle local-weight-merkle)
                 (= sender-layout-digest local-layout-digest)))
           (else #f)))))

;; Zero-trust receiver decision:
;; returns `'reject-drop`, `'mount-zero-gpu`, `'tie-reanchor-one-wave`, or `'slash-byzantine`.
(def (zero-trust-envelope-verify-verdict
       (envelope-sort : :symbol)
       (bucket-idx : :fixnum)
       (encoding : :symbol)
       (payload-bytes : :fixnum)
       (mac-valid? : :boolean)
       (claimed-risk-lcb-mnats : :fixnum)
       (tau-cert-mnats : :fixnum)
       (sender-vocab-id : :integer)
       (local-vocab-id : :integer)
       (sender-weight-merkle : :integer)
       (local-weight-merkle : :integer)
       (sender-layout-digest : :integer)
       (local-layout-digest : :integer)
       (has-tier-zero-ascent? : :boolean)
       (local-ascent-verified? : :boolean)
       (recv-margin-milli : :fixnum)
       (eps-hw-milli : :fixnum)) => :symbol
  (if (not (two-sort-envelope-structural-admissible?
             envelope-sort bucket-idx encoding payload-bytes mac-valid?
             claimed-risk-lcb-mnats tau-cert-mnats
             sender-vocab-id local-vocab-id
             sender-weight-merkle local-weight-merkle
             sender-layout-digest local-layout-digest))
    'reject-drop
    (if (eq? envelope-sort 'isomorphic)
      'mount-zero-gpu
      (if has-tier-zero-ascent?
        (if local-ascent-verified? 'mount-zero-gpu 'slash-byzantine)
        (let ((band (fx* 2 eps-hw-milli)))
          (cond
            ((fx> recv-margin-milli band) 'mount-zero-gpu)
            ((fx>= recv-margin-milli (fx- 0 band)) 'tie-reanchor-one-wave)
            (else 'slash-byzantine)))))))

(def (ping-pong-takeover-next-slot (recovered-active-slot : :fixnum)) => :fixnum
  (if (fx= (fxand recovered-active-slot 1) 0) 1 0))

(def (ping-pong-takeover-next-generation
       (recovered-gen : :integer)
       (local-prev-gen : :integer)) => :integer
  (+ (max recovered-gen local-prev-gen) 1))
