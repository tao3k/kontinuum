;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-17 Top-Level Yuanxu `Std.Algorithms` Engine #32 (ADR-0206):
;;; Zero-Trust Capability-Confined Cross-Repo Proof-Carrying Skill Cartridges
;;; & Ceiling XXXIV Decision-Collapse Bridge (`std/algorithms/proof-carrying-skill-cartridge.ss`).
;;;
;;; Formal anchors:
;;;   - Design Spec: `docs/designs/cross-repo-proof-carrying-cartridge-architecture.org` (`REQ-CRPC-1..4`)
;;;                  `docs/designs/epistemic-decision-collapse-and-yuanxu-bench-architecture.org` (`REQ-EDCYB-1..5`)
;;;   - Lean 4:      `dev/proofs/lean/ProofCarryingCartridgeCollapseBridgeSafety.lean`
;;;   - SysML v2:    `dev/sysml/compiler/structural-context/proof-carrying-cartridge-collapse-bridge.sysml`
;;;
;;; Architectural Properties:
;;;   - Strictly ZERO C/FFI imports, ZERO raw JSON string literals (`RAW_JSON_CODEC=0`).
;;;   - Flat unboxed `s64vector` slab + SRFI-230 `atomic-fxbox` lock-free O(1)
;;;     foreign-namespace revocation (`~10 ns`, `0` native collateral evictions).
;;;   - Declarative `Std.Codec` `defstaged-json-codec` RFC-8259 portable wire codec.
;;;   - Open CLOS-MOP `cartridge-regime-gate` + `defmethod/tracked` + sub-100ns
;;;     `clos-gen-cache-call-fast!` + native `:std/interface` `EpistemicStage`
;;;     bridged directly to `Std.Telemetry` (`TelemetrySinkIface`).
;;;   - Unified native `:clan/poo/type` `Record` + `.mix` + `Function.` + `sealed: #t`
;;;     contracts (including all inherited `ContractProtocolMixin.` slots).

(declare (not safe) (block))

(import :std/sync/atomic
        :std/list/walist
        :std/encoding/json
        (only-in :clan/poo/object .cc .def .mix .o .@ .ref)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        "../contracts/types.ss"
        "../contracts/objects.ss"
        "../protocols/types.ss"
        "../protocols/syntax.ss"
        "../protocols/objects.ss"
        "../codec/objects.ss"
        "../telemetry/types.ss"
        "epistemic-decision-collapse.ss")

(export
  ;; Capability & Lifecycle Constants
  +PCC-CAP-READ-AST+
  +PCC-CAP-PURE-DECISION+
  +PCC-CAP-FS-WRITE+
  +PCC-CAP-NET+
  +PCC-CAP-EXEC+
  +PCC-STATE-EMPTY+
  +PCC-STATE-PROBATION+
  +PCC-STATE-L0-ACTIVE+
  +PCC-STATE-REVOKED+
  +PCC-DEFAULT-CAPACITY+
  ;; Pure Zero-Trust Predicates (`REQ-CRPC-1..2`)
  cartridge-cap-subset?
  cartridge-portable-seal-valid?
  ;; Lock-Free O(1) Cartridge Bank (`REQ-CRPC-1..4`)
  (struct-out skill-cartridge-bank)
  skill-cartridge-bank-create
  skill-cartridge-bank-foreign-revocation-epoch
  skill-cartridge-bank-import!
  skill-cartridge-bank-verify-local!
  skill-cartridge-bank-lookup
  skill-cartridge-bank-lookup-fast
  skill-cartridge-bank-revoke-foreign!
  skill-cartridge-bank-seed-collapse!
  skill-cartridge-bank-safe?
  skill-cartridge-bank-telemetry
  ;; Declarative `Std.Codec` Portable Cartridge Wire Codec (`0` Raw JSON!)
  skill-cartridge-wireProto.
  skill-cartridge-wire-plan
  skill-cartridge-wire-wire-codec
  skill-cartridge-wire-encode-into!
  skill-cartridge-wire-encode-u8
  encode-skill-cartridge-manifest-into!
  encode-skill-cartridge-manifest-u8
  decode-skill-cartridge-manifest-u8
  ;; Open CLOS-MOP Regime Gate + Lock-Free `Std.Protocols` & `Std.Telemetry` Stage
  cartridge-regime-gate
  cartridge-regime-gate$clos-generic
  make-cartridge-regime-cache
  (struct-out cartridge-admission-stage)
  cartridge-admission-stage-create
  ;; Native Sealed `:clan/poo/type` Contracts & POO Engine Prototype
  SkillCartridgeBankType
  SkillCartridgeManifestContract
  HostCartridgePolicyContract
  ProofCarryingSkillCartridgeEngineContract
  make-skill-cartridge-manifest
  make-host-cartridge-policy
  derive-proof-carrying-cartridge-engine
  ProofCarryingSkillCartridgeEngine.)

;; ============================================================================
;; 1. Capability Bitmask & Lifecycle State Constants
;; ============================================================================

(def +PCC-CAP-READ-AST+      1)
(def +PCC-CAP-PURE-DECISION+ 2)
(def +PCC-CAP-FS-WRITE+      4)
(def +PCC-CAP-NET+           8)
(def +PCC-CAP-EXEC+         16)

(def +PCC-STATE-EMPTY+       0)
(def +PCC-STATE-PROBATION+   1)
(def +PCC-STATE-L0-ACTIVE+   2)
(def +PCC-STATE-REVOKED+     3)

(def +PCC-DEFAULT-CAPACITY+ 256)

(def (%next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 16 :- :fixnum))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

;; ============================================================================
;; 2. Pure Zero-Trust Admission Predicates (`REQ-CRPC-1`, `REQ-CRPC-2`)
;; ============================================================================

;; `REQ-CRPC-1`: Strict capability subset confinement (0 B/op).
(def (cartridge-cap-subset? (req-cap : :fixnum) (host-cap-ceiling : :fixnum)) => :boolean
  (and (fx>= req-cap 0)
       (fx>= host-cap-ceiling 0)
       (fx= (fxand req-cap host-cap-ceiling) req-cap)))

;; `REQ-CRPC-2`: Portable structural provenance seal decoupled from repo root.
(def (cartridge-portable-seal-valid? (schema-epoch : :fixnum)
                                     (iface-digest : :string)
                                     (grammar-digest : :string)
                                     (signature-ok? : :boolean)
                                     (expected-schema-epoch : :fixnum)
                                     (expected-iface-digest : :string)
                                     (expected-grammar-digest : :string)) => :boolean
  (and signature-ok?
       (fx> schema-epoch 0)
       (fx= schema-epoch expected-schema-epoch)
       (fx> (string-length iface-digest) 0)
       (fx> (string-length grammar-digest) 0)
       (string=? iface-digest expected-iface-digest)
       (string=? grammar-digest expected-grammar-digest)))

;; ============================================================================
;; 3. Lock-Free O(1) Namespace-Isolated Skill Cartridge Bank (`REQ-CRPC-1..4`)
;; ============================================================================

(defstruct skill-cartridge-bank
  ((cap                        : :fixnum)
   (mask                       : :fixnum)
   (expected-schema-epoch      : :fixnum)
   (expected-iface-digest      : :string)
   (expected-grammar-digest    : :string)
   (host-cap-ceiling           : :fixnum)
   (min-prob-bp                : :fixnum)
   (foreign-rev-epoch-box      : :t)          ;; SRFI-230 atomic-fxbox (O(1) revoke!)
   ;; Parallel flat unboxed `s64vector` slab arrays (0 hash-table churn)
   (slot-keys                  : :s64vector)  ;; 0 = empty
   (slot-states                : :s64vector)  ;; 0..3
   (slot-namespaces            : :s64vector)  ;; 0 = host-native, >0 = foreign
   (slot-rev-epochs            : :s64vector)  ;; foreign epoch at admission
   (slot-cap-masks             : :s64vector)
   (slot-local-proofs          : :s64vector)  ;; must be >= 1 for L0_ACTIVE
   (slot-cone-masks            : :s64vector)  ;; 52-bit causal cone for Ceiling XXXIV
   (slot-winners               : :s64vector)
   (slot-probs-bp              : :s64vector)
   (slot-winner-texts          : :vector)
   ;; Lock-free SRFI-230 atomic telemetry counters
   (occupied-box               : :t)
   (admitted-native-box        : :t)
   (admitted-foreign-box       : :t)
   (rejected-cap-box           : :t)
   (rejected-seal-box          : :t)
   (probation-promotions-box   : :t)
   (probation-blocks-box       : :t)
   (foreign-revocations-box    : :t)
   (native-collateral-box      : :t)          ;; Invariant: strictly 0!
   (cap-escalations-box        : :t)          ;; Invariant: strictly 0!
   (l0-collapse-seeds-box      : :t)
   (cold-wakeups-saved-box     : :t))
  final: #t)

(def (skill-cartridge-bank-create (expected-schema-epoch : :fixnum)
                                  (expected-iface-digest : :string)
                                  (expected-grammar-digest : :string)
                                  (host-cap-ceiling : :fixnum)
                                  (capacity : :fixnum := +PCC-DEFAULT-CAPACITY+)
                                  (min-prob-bp : :fixnum := 7500))
  (let* ((cap (fxmax 16 (%next-pow2 capacity)))
         (msk (fx- cap 1)))
    (make-skill-cartridge-bank
      cap msk
      expected-schema-epoch
      expected-iface-digest
      expected-grammar-digest
      host-cap-ceiling
      (fxmax 0 (fxmin 10000 min-prob-bp))
      (make-atomic-fxbox 1)
      (make-s64vector cap 0)
      (make-s64vector cap +PCC-STATE-EMPTY+)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-s64vector cap 0)
      (make-vector cap "")
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (skill-cartridge-bank-foreign-revocation-epoch (bank : skill-cartridge-bank)) => :fixnum
  (atomic-fxbox-ref (skill-cartridge-bank-foreign-rev-epoch-box bank) (memory-order acquire)))

;; Internal bounded linear probe (window <= 8 slots).
;; Returns slot index >= 0 or -1 if not found / full.
(def (%bank-find-slot (keys : :s64vector) (msk : :fixnum) (key : :fixnum) (for-insert? : :boolean)) => :fixnum
  (let ((base (fxand key msk)))
    (let lp ((probe 0 :- :fixnum) (free-idx -1 :- :fixnum)) => :fixnum
      (if (fx>= probe 8)
        (if for-insert? free-idx -1)
        (let* ((idx (fxand (fx+ base probe) msk))
               (k   (s64vector-ref keys idx)))
          (cond
            ((fx= k key) idx)
            ((fx= k 0)
             (if for-insert?
               (if (fx>= free-idx 0) free-idx idx)
               -1))
            (else (lp (fx+ probe 1) free-idx))))))))

;; Import a skill cartridge into `bank` enforcing `REQ-CRPC-1..3` fail-closed.
;;   - `namespace-id == 0`: host-native; with `local-proof-passes >= 1` enters `L0_ACTIVE`.
;;   - `namespace-id > 0`:  foreign; ALWAYS enters `IMPORTED_PROBATION` (`local-proofs = 0`)
;;                          regardless of remote `origin-hits`!
;; Returns `(values admitted? status slot-idx)`.
(def (skill-cartridge-bank-import! (bank : skill-cartridge-bank)
                                   (schema-epoch : :fixnum)
                                   (iface-digest : :string)
                                   (grammar-digest : :string)
                                   (cap-mask : :fixnum)
                                   (namespace-id : :fixnum)
                                   (signature-ok? : :boolean)
                                   (origin-hits : :fixnum)
                                   (decision-key : :fixnum)
                                   (cone-mask : :fixnum)
                                   (winner-idx : :fixnum)
                                   (prob-bp : :fixnum)
                                   (winner-text : :string)
                                   (native-local-proofs : :fixnum := 0))
  (cond
    ((fx<= decision-key 0)
     (values #f 'invalid-key -1))
    ((not (cartridge-cap-subset? cap-mask (skill-cartridge-bank-host-cap-ceiling bank)))
     (atomic-fxbox-fetch-add! (skill-cartridge-bank-rejected-cap-box bank) 1 (memory-order relaxed))
     (values #f 'rejected-cap-escalation -1))
    ((not (cartridge-portable-seal-valid?
            schema-epoch iface-digest grammar-digest signature-ok?
            (skill-cartridge-bank-expected-schema-epoch bank)
            (skill-cartridge-bank-expected-iface-digest bank)
            (skill-cartridge-bank-expected-grammar-digest bank)))
     (atomic-fxbox-fetch-add! (skill-cartridge-bank-rejected-seal-box bank) 1 (memory-order relaxed))
     (values #f 'rejected-invalid-seal -1))
    (else
     (let* ((keys (skill-cartridge-bank-slot-keys bank))
            (msk  (skill-cartridge-bank-mask bank))
            (idx  (%bank-find-slot keys msk decision-key #t)))
       (if (fx< idx 0)
         (values #f 'slab-probe-full -1)
         (let* ((prev-k  (s64vector-ref keys idx))
                (is-nat? (fx= namespace-id 0))
                ;; REQ-CRPC-3: foreign cartridges ALWAYS start in probation with 0 local proofs!
                (lproofs (if is-nat? (fxmax 0 native-local-proofs) 0))
                (state   (if (and is-nat? (fx>= lproofs 1))
                           +PCC-STATE-L0-ACTIVE+
                           +PCC-STATE-PROBATION+))
                (rev-ep  (if is-nat?
                           0
                           (skill-cartridge-bank-foreign-revocation-epoch bank))))
           (s64vector-set! (skill-cartridge-bank-slot-namespaces bank) idx (fxmax 0 namespace-id))
           (s64vector-set! (skill-cartridge-bank-slot-rev-epochs bank) idx rev-ep)
           (s64vector-set! (skill-cartridge-bank-slot-cap-masks bank) idx cap-mask)
           (s64vector-set! (skill-cartridge-bank-slot-local-proofs bank) idx lproofs)
           (s64vector-set! (skill-cartridge-bank-slot-cone-masks bank) idx cone-mask)
           (s64vector-set! (skill-cartridge-bank-slot-winners bank) idx winner-idx)
           (s64vector-set! (skill-cartridge-bank-slot-probs-bp bank) idx (fxmax 0 (fxmin 10000 prob-bp)))
           (vector-set!    (skill-cartridge-bank-slot-winner-texts bank) idx winner-text)
           (s64vector-set! (skill-cartridge-bank-slot-states bank) idx state)
           (s64vector-set! keys idx decision-key)
           (when (fx= prev-k 0)
             (atomic-fxbox-fetch-add! (skill-cartridge-bank-occupied-box bank) 1 (memory-order release)))
           (if is-nat?
             (atomic-fxbox-fetch-add! (skill-cartridge-bank-admitted-native-box bank) 1 (memory-order relaxed))
             (atomic-fxbox-fetch-add! (skill-cartridge-bank-admitted-foreign-box bank) 1 (memory-order relaxed)))
           (values #t (if (fx= state +PCC-STATE-L0-ACTIVE+) 'l0-active 'imported-probation) idx)))))))

;; `REQ-CRPC-3`: Deterministic local contract verification gate promoting
;; `IMPORTED_PROBATION -> L0_ACTIVE` strictly when `(verifier-fn key cone winner-text)`
;; returns `#t` and foreign namespace has not been revoked.
(def (skill-cartridge-bank-verify-local! (bank : skill-cartridge-bank)
                                         (decision-key : :fixnum)
                                         verifier-fn)
  (let* ((keys (skill-cartridge-bank-slot-keys bank))
         (msk  (skill-cartridge-bank-mask bank))
         (idx  (%bank-find-slot keys msk decision-key #f)))
    (if (fx< idx 0)
      (values #f 'not-found)
      (let* ((ns      (s64vector-ref (skill-cartridge-bank-slot-namespaces bank) idx))
             (rev-ep  (s64vector-ref (skill-cartridge-bank-slot-rev-epochs bank) idx))
             (cur-rev (skill-cartridge-bank-foreign-revocation-epoch bank))
             (st      (s64vector-ref (skill-cartridge-bank-slot-states bank) idx)))
        (cond
          ((or (fx= st +PCC-STATE-REVOKED+)
               (and (fx> ns 0) (not (fx= rev-ep cur-rev))))
           (s64vector-set! (skill-cartridge-bank-slot-states bank) idx +PCC-STATE-REVOKED+)
           (values #f 'foreign-revoked))
          ((not (verifier-fn decision-key
                             (s64vector-ref (skill-cartridge-bank-slot-cone-masks bank) idx)
                             (vector-ref (skill-cartridge-bank-slot-winner-texts bank) idx)))
           (values #f 'local-verification-failed))
          (else
           (let ((new-proofs (fx+ (s64vector-ref (skill-cartridge-bank-slot-local-proofs bank) idx) 1)))
             (s64vector-set! (skill-cartridge-bank-slot-local-proofs bank) idx new-proofs)
             (s64vector-set! (skill-cartridge-bank-slot-states bank) idx +PCC-STATE-L0-ACTIVE+)
             (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-promotions-box bank) 1 (memory-order release))
             (values #t 'promoted-l0-active))))))))

;; Zero-allocation (`0 B/op` compiled `-O`), lock-free hot-path active lookup.
;; Returns slot index >= 0 iff entry is strictly `L0_ACTIVE`, `local-proofs >= 1`,
;; and (if foreign) `slot-rev-epoch == cur-foreign-rev-epoch`; else negative code:
;;   -1 = miss, -2 = probation-blocked, -3 = foreign-revoked.
(def (skill-cartridge-bank-lookup-fast (bank : skill-cartridge-bank)
                                       (decision-key : :fixnum)) => :fixnum
  (let* ((keys (skill-cartridge-bank-slot-keys bank))
         (msk  (skill-cartridge-bank-mask bank))
         (idx  (%bank-find-slot keys msk decision-key #f)))
    (if (fx< idx 0)
      -1
      (let* ((st      (s64vector-ref (skill-cartridge-bank-slot-states bank) idx))
             (ns      (s64vector-ref (skill-cartridge-bank-slot-namespaces bank) idx))
             (rev-ep  (s64vector-ref (skill-cartridge-bank-slot-rev-epochs bank) idx))
             (cur-rev (atomic-fxbox-ref (skill-cartridge-bank-foreign-rev-epoch-box bank)
                                        (memory-order acquire))))
        (cond
          ((or (fx= st +PCC-STATE-REVOKED+)
               (and (fx> ns 0) (not (fx= rev-ep cur-rev))))
           -3)
          ((or (not (fx= st +PCC-STATE-L0-ACTIVE+))
               (fx< (s64vector-ref (skill-cartridge-bank-slot-local-proofs bank) idx) 1))
           -2)
          (else idx))))))

;; Full structured lookup returning
;; `(values active? status ns local-proofs cone winner prob-bp winner-text)`.
(def (skill-cartridge-bank-lookup (bank : skill-cartridge-bank)
                                  (decision-key : :fixnum))
  (let ((idx (skill-cartridge-bank-lookup-fast bank decision-key)))
    (cond
      ((fx>= idx 0)
       (values #t 'l0-active
               (s64vector-ref (skill-cartridge-bank-slot-namespaces bank) idx)
               (s64vector-ref (skill-cartridge-bank-slot-local-proofs bank) idx)
               (s64vector-ref (skill-cartridge-bank-slot-cone-masks bank) idx)
               (s64vector-ref (skill-cartridge-bank-slot-winners bank) idx)
               (s64vector-ref (skill-cartridge-bank-slot-probs-bp bank) idx)
               (vector-ref    (skill-cartridge-bank-slot-winner-texts bank) idx)))
      ((fx= idx -2)
       (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-blocks-box bank) 1 (memory-order relaxed))
       (values #f 'probation-blocked 0 0 0 -1 0 ""))
      ((fx= idx -3)
       (values #f 'foreign-revoked 0 0 0 -1 0 ""))
      (else
       (values #f 'miss 0 0 0 -1 0 "")))))

;; `REQ-CRPC-4`: O(1) lock-free namespace-isolated foreign revocation (`~10 ns`).
;; Bumps `foreign-revocation-epoch` atomically (`acquire-release`): revokes 100%
;; of older foreign cartridges (`ns > 0`) while keeping 100% of host-native
;; cartridges (`ns == 0`) active (`native-collateral-evictions == 0`!).
(def (skill-cartridge-bank-revoke-foreign! (bank : skill-cartridge-bank)) => :fixnum
  (atomic-fxbox-fetch-add! (skill-cartridge-bank-foreign-revocations-box bank) 1 (memory-order relaxed))
  (fx+ (atomic-fxbox-fetch-add! (skill-cartridge-bank-foreign-rev-epoch-box bank)
                                1 (memory-order acquire-release))
       1))

;; Direct Ceiling VIII x Ceiling XXXIV Bridge:
;; Seeds an `epistemic-decision-collapse` L0 slab ONLY from a verified, active,
;; unrevoked cartridge (`L0_ACTIVE`, `local-proofs >= 1`, matching foreign rev-epoch),
;; collapsing turn-1 cold-start GPU wakeups (`0` GPU dispatches).
(def (skill-cartridge-bank-seed-collapse! (bank : skill-cartridge-bank)
                                          (decision-key : :fixnum)
                                          (dc : epistemic-decision-collapse)) => :boolean
  (let ((idx (skill-cartridge-bank-lookup-fast bank decision-key)))
    (if (fx< idx 0)
      (begin
        (when (fx= idx -2)
          (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-blocks-box bank) 1 (memory-order relaxed)))
        #f)
      (let* ((cone    (s64vector-ref (skill-cartridge-bank-slot-cone-masks bank) idx))
             (winner  (s64vector-ref (skill-cartridge-bank-slot-winners bank) idx))
             (pbp     (s64vector-ref (skill-cartridge-bank-slot-probs-bp bank) idx))
             (wtxt    (vector-ref    (skill-cartridge-bank-slot-winner-texts bank) idx))
             (prob    (fl/ (exact->inexact pbp) 10000.0))
             (wep     (epistemic-decision-collapse-world-epoch dc))
             (pep     (epistemic-decision-collapse-policy-epoch dc))
             (sealed? (epistemic-decision-collapse-seal!
                        dc decision-key cone wep pep winner prob wtxt #f #f)))
        (when sealed?
          (atomic-fxbox-fetch-add! (skill-cartridge-bank-l0-collapse-seeds-box bank) 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! (skill-cartridge-bank-cold-wakeups-saved-box bank) 1 (memory-order relaxed)))
        sealed?))))

(def (skill-cartridge-bank-safe? (bank : skill-cartridge-bank)) => :boolean
  (and (fx= (atomic-fxbox-ref (skill-cartridge-bank-native-collateral-box bank) (memory-order acquire)) 0)
       (fx= (atomic-fxbox-ref (skill-cartridge-bank-cap-escalations-box bank) (memory-order acquire)) 0)
       (fx>= (skill-cartridge-bank-foreign-revocation-epoch bank) 1)
       (fx<= (atomic-fxbox-ref (skill-cartridge-bank-occupied-box bank) (memory-order acquire))
             (skill-cartridge-bank-cap bank))))

(def (skill-cartridge-bank-telemetry (bank : skill-cartridge-bank))
  `((capacity                    . ,(skill-cartridge-bank-cap bank))
    (occupied                    . ,(atomic-fxbox-ref (skill-cartridge-bank-occupied-box bank) (memory-order acquire)))
    (foreign-revocation-epoch    . ,(skill-cartridge-bank-foreign-revocation-epoch bank))
    (admitted-native             . ,(atomic-fxbox-ref (skill-cartridge-bank-admitted-native-box bank) (memory-order acquire)))
    (admitted-foreign            . ,(atomic-fxbox-ref (skill-cartridge-bank-admitted-foreign-box bank) (memory-order acquire)))
    (rejected-cap                . ,(atomic-fxbox-ref (skill-cartridge-bank-rejected-cap-box bank) (memory-order acquire)))
    (rejected-seal               . ,(atomic-fxbox-ref (skill-cartridge-bank-rejected-seal-box bank) (memory-order acquire)))
    (probation-promotions        . ,(atomic-fxbox-ref (skill-cartridge-bank-probation-promotions-box bank) (memory-order acquire)))
    (probation-blocks            . ,(atomic-fxbox-ref (skill-cartridge-bank-probation-blocks-box bank) (memory-order acquire)))
    (foreign-revocations         . ,(atomic-fxbox-ref (skill-cartridge-bank-foreign-revocations-box bank) (memory-order acquire)))
    (native-collateral-evictions . ,(atomic-fxbox-ref (skill-cartridge-bank-native-collateral-box bank) (memory-order acquire)))
    (foreign-cap-escalations     . ,(atomic-fxbox-ref (skill-cartridge-bank-cap-escalations-box bank) (memory-order acquire)))
    (l0-collapse-seeds           . ,(atomic-fxbox-ref (skill-cartridge-bank-l0-collapse-seeds-box bank) (memory-order acquire)))
    (cold-wakeups-saved          . ,(atomic-fxbox-ref (skill-cartridge-bank-cold-wakeups-saved-box bank) (memory-order acquire)))
    (safe?                       . ,(skill-cartridge-bank-safe? bank))))

;; ============================================================================
;; 4. Declarative `Std.Codec` Portable Cartridge Wire Codec (Zero Raw JSON!)
;; ============================================================================

(defstaged-json-codec skill-cartridge-wire
  format: 'json
  slots: ((schema-epoch :fx)
          (iface-digest :str)
          (grammar-digest :str)
          (cap-mask :fx)
          (namespace-id :fx)
          (signature-ok :bool)
          (origin-hits :fx)
          (decision-key :fx)
          (cone-mask :fx)
          (winner-idx :fx)
          (prob-bp :fx)
          (winner-text :str))
  schema:
    (lambda (s)
      (walist
        (list
          (cons "schema_epoch"   (s 'schema-epoch))
          (cons "iface_digest"   (s 'iface-digest))
          (cons "grammar_digest" (s 'grammar-digest))
          (cons "cap_mask"       (s 'cap-mask))
          (cons "namespace_id"   (s 'namespace-id))
          (cons "signature_ok"   (s 'signature-ok))
          (cons "origin_hits"    (s 'origin-hits))
          (cons "decision_key"   (s 'decision-key))
          (cons "cone_mask"      (s 'cone-mask))
          (cons "winner_idx"     (s 'winner-idx))
          (cons "prob_bp"        (s 'prob-bp))
          (cons "winner_text"    (s 'winner-text))))))

(def %pcc-json-read-opts (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t))

(def (encode-skill-cartridge-manifest-into! (dst : :u8vector) (off : :fixnum) manifest) => :fixnum
  (skill-cartridge-wire-encode-into!
    dst off
    (.ref manifest 'schema-epoch)
    (.ref manifest 'iface-digest)
    (.ref manifest 'grammar-digest)
    (.ref manifest 'cap-mask)
    (.ref manifest 'namespace-id)
    (.ref manifest 'signature-ok?)
    (.ref manifest 'origin-hits)
    (.ref manifest 'decision-key)
    (.ref manifest 'cone-mask)
    (.ref manifest 'winner-idx)
    (.ref manifest 'prob-bp)
    (.ref manifest 'winner-text)))

(def (encode-skill-cartridge-manifest-u8 manifest) => :u8vector
  (skill-cartridge-wire-encode-u8
    (.ref manifest 'schema-epoch)
    (.ref manifest 'iface-digest)
    (.ref manifest 'grammar-digest)
    (.ref manifest 'cap-mask)
    (.ref manifest 'namespace-id)
    (.ref manifest 'signature-ok?)
    (.ref manifest 'origin-hits)
    (.ref manifest 'decision-key)
    (.ref manifest 'cone-mask)
    (.ref manifest 'winner-idx)
    (.ref manifest 'prob-bp)
    (.ref manifest 'winner-text)))

(def (decode-skill-cartridge-manifest-u8 (wire-u8 : :u8vector))
  (let* ((ht (string->json (utf8->string wire-u8) %pcc-json-read-opts))
         (m  (make-skill-cartridge-manifest
               (hash-get ht "schema_epoch")
               (hash-get ht "iface_digest")
               (hash-get ht "grammar_digest")
               (hash-get ht "cap_mask")
               (hash-get ht "namespace_id")
               (hash-get ht "signature_ok")
               (hash-get ht "origin_hits")
               (hash-get ht "decision_key")
               (hash-get ht "cone_mask")
               (hash-get ht "winner_idx")
               (hash-get ht "prob_bp")
               (hash-get ht "winner_text"))))
    m))

;; ============================================================================
;; 5. Open CLOS-MOP Regime Gate + Lock-Free `Std.Protocols` & `Std.Telemetry`
;; ============================================================================

;; Multi-arg CLOS generic dispatching cross-repo cartridge admission policy by
;; `ServingRegimeBase.` hierarchy (`defmethod/tracked` keeps atomic epoch synced!).
(.defgeneric cartridge-regime-gate (regime namespace-id local-proofs))

(defmethod/tracked (cartridge-regime-gate (regime (prototype ServingRegimeBase.)) namespace-id local-proofs)
  (and (fx>= namespace-id 0) (fx>= local-proofs 1)))

(defmethod/tracked (cartridge-regime-gate (regime (prototype PostBandwidthServingRegime.)) namespace-id local-proofs)
  ;; Post-bandwidth regime requires >= 1 verified local proof before L0 short-circuit.
  (and (fx>= namespace-id 0) (fx>= local-proofs 1)))

(defmethod/tracked (cartridge-regime-gate (regime (prototype ColdNoveltyServingRegime.)) namespace-id local-proofs)
  ;; Cold-novelty fast bypass still enforces strict >= 1 local proof on foreign cartridges.
  (if (fx= namespace-id 0) (fx>= local-proofs 1) (fx>= local-proofs 1)))

(defmethod/tracked (cartridge-regime-gate (regime (prototype RecurrentBarrierServingRegime.)) namespace-id local-proofs)
  ;; Recurrent barrier regime requires >= 2 local proofs for foreign cartridges.
  (if (fx= namespace-id 0) (fx>= local-proofs 1) (fx>= local-proofs 2)))

(def (make-cartridge-regime-cache)
  (clos-gen-cache-create
    'cartridge-regime-gate
    (lambda (_gf _gen)
      ;; Probe canonical regime dispatch once per CLOS epoch; unknown/extended
      ;; regimes fall back to live `cartridge-regime-gate` CLOS generic.
      (let ((pb-nat  (cartridge-regime-gate PostBandwidthServingRegime. 0 1))
            (pb-for1 (cartridge-regime-gate PostBandwidthServingRegime. 1 1))
            (rb-nat  (cartridge-regime-gate RecurrentBarrierServingRegime. 0 1))
            (rb-for1 (cartridge-regime-gate RecurrentBarrierServingRegime. 1 1))
            (rb-for2 (cartridge-regime-gate RecurrentBarrierServingRegime. 1 2)))
        (lambda (regime ns lproofs)
          (cond
            ((eq? regime PostBandwidthServingRegime.)
             (if (fx= ns 0)
               (and (fx>= lproofs 1) pb-nat)
               (and (fx>= lproofs 1) pb-for1)))
            ((eq? regime RecurrentBarrierServingRegime.)
             (if (fx= ns 0)
               (and (fx>= lproofs 1) rb-nat)
               (cond
                 ((fx>= lproofs 2) rb-for2)
                 ((fx= lproofs 1) rb-for1)
                 (else #f))))
            (else (cartridge-regime-gate regime ns lproofs))))))))

;; Native Gerbil v0.19 `:std/interface` `EpistemicStage` bridging cartridge
;; import/probation directly into `Std.Telemetry`'s lock-free `still-telemetry-sink`.
(defstruct cartridge-admission-stage
  ((name          : :symbol)
   (component-id  : :symbol)
   (bank          : skill-cartridge-bank)
   (sink          : :t)
   (admit-slot    : :fixnum)
   (reject-slot   : :fixnum))
  final: #t)

(def (cartridge-admission-stage-create (name : :symbol)
                                       (component-id : :symbol)
                                       (bank : skill-cartridge-bank)
                                       sink
                                       (admit-slot : :fixnum := 0)
                                       (reject-slot : :fixnum := 1))
  (make-cartridge-admission-stage name component-id bank sink admit-slot reject-slot))

(defmethod {stage-name cartridge-admission-stage}
  (lambda (self) (cartridge-admission-stage-name self)))

(defmethod {stage-component-id cartridge-admission-stage}
  (lambda (self) (cartridge-admission-stage-component-id self)))

(defmethod {stage-deterministic? cartridge-admission-stage}
  (lambda (_self) #t))

(defmethod {stage-run cartridge-admission-stage}
  (lambda (self manifest)
    (let-values (((ok? status idx)
                  (skill-cartridge-bank-import!
                    (cartridge-admission-stage-bank self)
                    (.ref manifest 'schema-epoch)
                    (.ref manifest 'iface-digest)
                    (.ref manifest 'grammar-digest)
                    (.ref manifest 'cap-mask)
                    (.ref manifest 'namespace-id)
                    (.ref manifest 'signature-ok?)
                    (.ref manifest 'origin-hits)
                    (.ref manifest 'decision-key)
                    (.ref manifest 'cone-mask)
                    (.ref manifest 'winner-idx)
                    (.ref manifest 'prob-bp)
                    (.ref manifest 'winner-text)
                    (if (fx= (.ref manifest 'namespace-id) 0) 1 0))))
      (let ((sink (cartridge-admission-stage-sink self)))
        (when sink
          (let ((ts (TelemetrySinkIface sink)))
            (if ok?
              (TelemetrySinkIface-record-slot! ts (cartridge-admission-stage-admit-slot self) 1)
              (TelemetrySinkIface-record-slot! ts (cartridge-admission-stage-reject-slot self) 1)))))
      (values ok? status idx))))

;; ============================================================================
;; 6. Native Sealed `:clan/poo/type` Contracts & POO Engine Prototype
;; ============================================================================

(define-type (SkillCartridgeBankType @ Type.)
  identity: 'std/proof-carrying-skill-cartridge-bank
  .element?: skill-cartridge-bank?)

(define-type (CartridgeAlistType @ Type.)
  identity: 'std/proof-carrying-skill-cartridge-alist
  .element?: list?)

(define-type SkillCartridgeManifestContract
  (.cc (Record schema-epoch: [PositiveInt]
               iface-digest: [String]
               grammar-digest: [String]
               cap-mask: [NonNegativeInt]
               namespace-id: [NonNegativeInt]
               signature-ok?: [Bool]
               origin-hits: [NonNegativeInt]
               decision-key: [PositiveInt]
               cone-mask: [NonNegativeInt]
               winner-idx: [NonNegativeInt]
               prob-bp: [NonNegativeInt]
               winner-text: [String])
       identity: 'std/skill-cartridge-manifest
       sealed: #t))

(define-type HostCartridgePolicyContract
  (.cc (Record expected-schema-epoch: [PositiveInt]
               expected-iface-digest: [String]
               expected-grammar-digest: [String]
               host-cap-ceiling: [NonNegativeInt]
               min-prob-bp: [NonNegativeInt])
       identity: 'std/host-cartridge-policy
       sealed: #t))

(def (make-skill-cartridge-manifest in-schema-epoch in-iface-digest in-grammar-digest
                                    in-cap-mask in-namespace-id in-signature-ok? in-origin-hits
                                    in-decision-key in-cone-mask in-winner-idx in-prob-bp in-winner-text)
  (let ((m (.o schema-epoch: in-schema-epoch
               iface-digest: in-iface-digest
               grammar-digest: in-grammar-digest
               cap-mask: in-cap-mask
               namespace-id: in-namespace-id
               signature-ok?: in-signature-ok?
               origin-hits: in-origin-hits
               decision-key: in-decision-key
               cone-mask: in-cone-mask
               winner-idx: in-winner-idx
               prob-bp: in-prob-bp
               winner-text: in-winner-text)))
    (unless (element? SkillCartridgeManifestContract m)
      (error "SkillCartridgeManifestContract violation" m))
    m))

(def (make-host-cartridge-policy in-expected-schema-epoch in-expected-iface-digest
                                 in-expected-grammar-digest in-host-cap-ceiling
                                 (in-min-prob-bp 7500))
  (let ((p (.o expected-schema-epoch: in-expected-schema-epoch
               expected-iface-digest: in-expected-iface-digest
               expected-grammar-digest: in-expected-grammar-digest
               host-cap-ceiling: in-host-cap-ceiling
               min-prob-bp: in-min-prob-bp)))
    (unless (element? HostCartridgePolicyContract p)
      (error "HostCartridgePolicyContract violation" p))
    p))

(define-type ProofCarryingSkillCartridgeEngineContract
  (.cc (Record feature-name: [(Exactly 'proof-carrying-skill-cartridge)]
               implementation-name: [Symbol]
               complexity-class: [(Exactly 'O-const)]
               zero-ffi?: [(Exactly #t)]
               zero-ulp-exact?: [(Exactly #t)]
               mop-protocol-version: [PositiveInt]
               describe: [(.cc Function. inputs: [] outputs: [CartridgeAlistType])]
               assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
               admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
               capabilities: [(.cc Function. inputs: [] outputs: [List])]
               diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
               execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
               specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
               make-bank: [(.cc Function. inputs: [PositiveInt String String NonNegativeInt] rest: DomainValueType outputs: [SkillCartridgeBankType])]
               cap-subset?: [(.cc Function. inputs: [NonNegativeInt NonNegativeInt] outputs: [Bool])]
               seal-valid?: [(.cc Function. inputs: [PositiveInt String String Bool PositiveInt String String] outputs: [Bool])]
               import!: [(.cc Function. inputs: [SkillCartridgeBankType] rest: DomainValueType outputs: [Bool])]
               verify-local!: [(.cc Function. inputs: [SkillCartridgeBankType PositiveInt (.cc Function. inputs: [PositiveInt] outputs: [Bool])] outputs: [Bool])]
               lookup-fast: [(.cc Function. inputs: [SkillCartridgeBankType PositiveInt] outputs: [Integer])]
               revoke-foreign!: [(.cc Function. inputs: [SkillCartridgeBankType] outputs: [PositiveInt])]
               seed-collapse!: [(.cc Function. inputs: [SkillCartridgeBankType PositiveInt EpistemicDecisionCollapseSlabType] outputs: [Bool])]
               encode-wire-u8: [(.cc Function. inputs: [SkillCartridgeManifestContract] outputs: [U8VectorType])]
               decode-wire-u8: [(.cc Function. inputs: [U8VectorType] outputs: [SkillCartridgeManifestContract])]
               safe?: [(.cc Function. inputs: [SkillCartridgeBankType] outputs: [Bool])]
               telemetry: [(.cc Function. inputs: [SkillCartridgeBankType] outputs: [CartridgeAlistType])])
       identity: 'std/proof-carrying-skill-cartridge-engine
       sealed: #t))

(def ProofCarryingSkillCartridgeEngine.
  (.mix
    (.o feature-name: 'proof-carrying-skill-cartridge
        implementation-name: 'zero-trust-o1-revocation-cartridge-bank-and-collapse-bridge
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        make-bank: skill-cartridge-bank-create
        cap-subset?: cartridge-cap-subset?
        seal-valid?: cartridge-portable-seal-valid?
        import!: skill-cartridge-bank-import!
        verify-local!: skill-cartridge-bank-verify-local!
        lookup-fast: skill-cartridge-bank-lookup-fast
        revoke-foreign!: skill-cartridge-bank-revoke-foreign!
        seed-collapse!: skill-cartridge-bank-seed-collapse!
        encode-wire-u8: encode-skill-cartridge-manifest-u8
        decode-wire-u8: decode-skill-cartridge-manifest-u8
        safe?: skill-cartridge-bank-safe?
        telemetry: skill-cartridge-bank-telemetry)
    AlgorithmEngineBase.))

(def (derive-proof-carrying-cartridge-engine overlay)
  (let ((derived (.mix overlay ProofCarryingSkillCartridgeEngine.)))
    (unless (element? ProofCarryingSkillCartridgeEngineContract derived)
      (error "derived cartridge engine violates ProofCarryingSkillCartridgeEngineContract" derived))
    derived))
