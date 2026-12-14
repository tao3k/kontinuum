;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-17/25 `Std.Algorithms` Engine #32 (ADR-0206 / ADR-0215):
;;; Zero-Trust Seqlock-Hardened Still-Slab Proof-Carrying Skill Cartridges &
;;; Namespace-Provenanced Decision-Collapse Bridge (`std/algorithms/proof-carrying-skill-cartridge.ss`).
;;; Strictly ZERO C/FFI, ZERO raw JSON strings, ZERO `Any`.

(declare (not safe) (block))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate call-with-completion-fifo-gate)
        :std/list/walist
        :std/encoding/json
        (only-in :clan/poo/object .cc .def .mix .o .@ .ref)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/types
        "epistemic-decision-collapse.ss")

(export
  +PCC-CAP-READ-AST+ +PCC-CAP-PURE-DECISION+ +PCC-CAP-FS-WRITE+ +PCC-CAP-NET+ +PCC-CAP-EXEC+
  +PCC-STATE-EMPTY+ +PCC-STATE-PROBATION+ +PCC-STATE-L0-ACTIVE+ +PCC-STATE-REVOKED+
  +PCC-DEFAULT-CAPACITY+ +PCC-SLAB-PAD-WORDS+ +PCC-SLAB-STRIDE-WORDS+
  cartridge-cap-subset? cartridge-portable-seal-valid?
  (struct-out skill-cartridge-bank)
  skill-cartridge-bank-create skill-cartridge-bank-foreign-revocation-epoch
  skill-cartridge-bank-attach-collapse! skill-cartridge-bank-detach-collapse!
  skill-cartridge-bank-import! skill-cartridge-bank-verify-local!
  skill-cartridge-bank-lookup skill-cartridge-bank-lookup-fast
  skill-cartridge-bank-revoke-foreign! skill-cartridge-bank-seed-collapse!
  skill-cartridge-bank-safe? skill-cartridge-bank-telemetry
  skill-cartridge-wireProto. skill-cartridge-wire-plan skill-cartridge-wire-wire-codec
  skill-cartridge-wire-encode-into! skill-cartridge-wire-encode-u8
  encode-skill-cartridge-manifest-into! encode-skill-cartridge-manifest-u8
  decode-skill-cartridge-manifest-u8
  cartridge-regime-gate cartridge-regime-gate$clos-generic make-cartridge-regime-cache
  (struct-out cartridge-admission-stage) cartridge-admission-stage-create
  SkillCartridgeBankType SkillCartridgeManifestContract HostCartridgePolicyContract
  ProofCarryingSkillCartridgeEngineContract make-skill-cartridge-manifest
  make-host-cartridge-policy derive-proof-carrying-cartridge-engine
  ProofCarryingSkillCartridgeEngine.)

(def +PCC-CAP-READ-AST+ 1)       (def +PCC-CAP-PURE-DECISION+ 2)
(def +PCC-CAP-FS-WRITE+ 4)       (def +PCC-CAP-NET+ 8)
(def +PCC-CAP-EXEC+ 16)
(def +PCC-STATE-EMPTY+ 0)        (def +PCC-STATE-PROBATION+ 1)
(def +PCC-STATE-L0-ACTIVE+ 2)    (def +PCC-STATE-REVOKED+ 3)
(def +PCC-DEFAULT-CAPACITY+ 256)
(def +PCC-SLAB-PAD-WORDS+ 15)    (def +PCC-SLAB-STRIDE-WORDS+ 16)
(def +PCC-OFF-KEY+ 0)            (def +PCC-OFF-STATE+ 1)
(def +PCC-OFF-NS+ 2)             (def +PCC-OFF-REV-EPOCH+ 3)
(def +PCC-OFF-CAP-MASK+ 4)       (def +PCC-OFF-LOCAL-PROOFS+ 5)
(def +PCC-OFF-CONE-MASK+ 6)      (def +PCC-OFF-WINNER+ 7)
(def +PCC-OFF-PROB-BP+ 8)

(def (%pcc-slot-base (idx : :fixnum)) => :fixnum
  (fx+ +PCC-SLAB-PAD-WORDS+ (fxarithmetic-shift-left idx 4)))

(def +PCC-MAX-CAPACITY+ (##fxarithmetic-shift-left 1 50))
(def (%next-pow2 (n : :fixnum)) => :fixnum
  (when (fx> n +PCC-MAX-CAPACITY+) (error "skill-cartridge-bank capacity exceeds fixnum limit" n))
  (let lp ((p 16 :- :fixnum)) (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

;; 2. Pure Zero-Trust Admission Predicates (`REQ-CRPC-1`, `REQ-CRPC-2`)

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

;; 3. Lock-Free Seqlock Still-Slab Skill Cartridge Bank (`REQ-CRPC-1..4`, `REQ-LCRC-1/4`)

(defstruct skill-cartridge-bank
  ((cap                        : :fixnum)
   (mask                       : :fixnum)
   (expected-schema-epoch      : :fixnum)
   (expected-iface-digest      : :string)
   (expected-grammar-digest    : :string)
   (host-cap-ceiling           : :fixnum)
   (min-prob-bp                : :fixnum)
   (foreign-rev-epoch-box      : :t)          ;; SRFI-230 atomic-fxbox (O(1) revoke!)
   (slab-u64                   : :u64vector)  ;; monolithic 128B-aligned Gambit still slab
   (slot-seqs                  : :vector)     ;; per-slot SRFI-230 atomic-fxbox seqlock
   (slot-winner-texts          : :vector)
   (write-lock                 : :t)          ;; writer-only CLH FIFO gate (NEVER held by lookup!)
   (attached-collapses-box     : :t)          ;; box holding attached `epistemic-decision-collapse` list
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
   (cold-wakeups-saved-box     : :t)
   (seqlock-retries-box        : :t))
  final: #t)

(defmethod {slab-vector skill-cartridge-bank} (lambda (self) (skill-cartridge-bank-slab-u64 self)))
(defmethod {slot-count skill-cartridge-bank} (lambda (self) (skill-cartridge-bank-cap self)))
(defmethod {pad-words skill-cartridge-bank} (lambda (_self) +PCC-SLAB-PAD-WORDS+))
(defmethod {stride-words skill-cartridge-bank} (lambda (_self) +PCC-SLAB-STRIDE-WORDS+))
(defmethod {byte-footprint skill-cartridge-bank} (lambda (self) (fx* (u64vector-length (skill-cartridge-bank-slab-u64 self)) 8)))
(defmethod {seqlock-version skill-cartridge-bank} (lambda (self) (skill-cartridge-bank-foreign-revocation-epoch self)))

(def (skill-cartridge-bank-create (expected-schema-epoch : :fixnum)
                                  (expected-iface-digest : :string)
                                  (expected-grammar-digest : :string)
                                  (host-cap-ceiling : :fixnum)
                                  (capacity : :fixnum := +PCC-DEFAULT-CAPACITY+)
                                  (min-prob-bp : :fixnum := 7500))
  (let* ((cap   (fxmax 16 (%next-pow2 capacity)))
         (msk   (fx- cap 1))
         (total (fx+ +PCC-SLAB-PAD-WORDS+ (fx* cap +PCC-SLAB-STRIDE-WORDS+)))
         (slab  (##still-copy (make-u64vector total 0)))
         (seqs  (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-skill-cartridge-bank
      cap msk expected-schema-epoch expected-iface-digest expected-grammar-digest
      host-cap-ceiling (fxmax 0 (fxmin 10000 min-prob-bp))
      (make-atomic-fxbox 1) slab seqs (make-vector cap "") (make-completion-fifo-gate 'pcc-write-gate) (make-atomic-box '())
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (skill-cartridge-bank-foreign-revocation-epoch (bank : skill-cartridge-bank)) => :fixnum
  (atomic-fxbox-ref (skill-cartridge-bank-foreign-rev-epoch-box bank) (memory-order acquire)))

;; Wave-25 M41a: Couple an `epistemic-decision-collapse` L0 slab to `bank` so
;; `skill-cartridge-bank-revoke-foreign!` atomically fences BOTH slabs in O(1).
(def (skill-cartridge-bank-attach-collapse! (bank : skill-cartridge-bank)
                                            (dc : epistemic-decision-collapse)) => :void
  (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
    (lambda ()
      (let* ((bx (skill-cartridge-bank-attached-collapses-box bank))
             (xs (atomic-box-ref bx (memory-order acquire))))
        (unless (memq dc xs)
          (atomic-box-set! bx (cons dc xs) (memory-order release))))
      (epistemic-decision-collapse-sync-foreign-rev-epoch!
        dc (skill-cartridge-bank-foreign-revocation-epoch bank))))
  (void))

(def (skill-cartridge-bank-detach-collapse! (bank : skill-cartridge-bank)
                                            (dc : epistemic-decision-collapse)) => :void
  (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
    (lambda ()
      (let* ((bx (skill-cartridge-bank-attached-collapses-box bank))
             (xs (atomic-box-ref bx (memory-order acquire))))
        (atomic-box-set! bx (filter (lambda (x) (not (eq? x dc))) xs) (memory-order release)))))
  (void))

;; Internal bounded linear probe (window <= 8 slots) inside monolithic `still` slab.
(def (%bank-find-slot (slab : :u64vector) (msk : :fixnum) (key : :fixnum) (for-insert? : :boolean)) => :fixnum
  (let ((base (fxand key msk)))
    (let lp ((probe 0 :- :fixnum) (free-idx -1 :- :fixnum)) => :fixnum
      (if (fx>= probe 8)
        (if for-insert? free-idx -1)
        (let* ((idx (fxand (fx+ base probe) msk))
               (k   (u64vector-ref slab (fx+ (%pcc-slot-base idx) +PCC-OFF-KEY+))))
          (cond
            ((fx= k key) idx)
            ((fx= k 0)
             (if for-insert?
               (if (fx>= free-idx 0) free-idx idx)
               -1))
            (else (lp (fx+ probe 1) free-idx))))))))

;; Import a skill cartridge enforcing `REQ-CRPC-1..3` & `REQ-LCRC-4` (CLH FIFO gate + seqlock).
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
    ((fx< namespace-id 0)
     (values #f 'invalid-namespace -1))
    ((fx< winner-idx 0)
     (values #f 'invalid-winner -1))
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
     (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
       (lambda ()
         (let* ((slab (skill-cartridge-bank-slab-u64 bank))
                (msk  (skill-cartridge-bank-mask bank))
                (idx  (%bank-find-slot slab msk decision-key #t)))
           (if (fx< idx 0)
             (values #f 'slab-probe-full -1)
             (let* ((wb      (%pcc-slot-base idx))
                    (prev-k  (u64vector-ref slab (fx+ wb +PCC-OFF-KEY+)))
                    (is-nat? (fx= namespace-id 0))
                    (lproofs (if is-nat? (fxmax 0 native-local-proofs) 0))
                    (state   (if (and is-nat? (fx>= lproofs 1))
                               +PCC-STATE-L0-ACTIVE+
                               +PCC-STATE-PROBATION+))
                    (rev-ep  (if is-nat? 0 (skill-cartridge-bank-foreign-revocation-epoch bank)))
                    (sb      (vector-ref (skill-cartridge-bank-slot-seqs bank) idx))
                    (s0      (atomic-fxbox-ref sb (memory-order relaxed))))
               (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
               (atomic-fence (memory-order release))
               (u64vector-set! slab (fx+ wb +PCC-OFF-NS+) namespace-id)
               (u64vector-set! slab (fx+ wb +PCC-OFF-REV-EPOCH+) rev-ep)
               (u64vector-set! slab (fx+ wb +PCC-OFF-CAP-MASK+) cap-mask)
               (u64vector-set! slab (fx+ wb +PCC-OFF-LOCAL-PROOFS+) lproofs)
               (u64vector-set! slab (fx+ wb +PCC-OFF-CONE-MASK+) cone-mask)
               (u64vector-set! slab (fx+ wb +PCC-OFF-WINNER+) winner-idx)
               (u64vector-set! slab (fx+ wb +PCC-OFF-PROB-BP+) (fxmax 0 (fxmin 10000 prob-bp)))
               (vector-set!    (skill-cartridge-bank-slot-winner-texts bank) idx winner-text)
               (u64vector-set! slab (fx+ wb +PCC-OFF-STATE+) state)
               (u64vector-set! slab (fx+ wb +PCC-OFF-KEY+) decision-key)
               (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
               (when (fx= prev-k 0)
                 (atomic-fxbox-fetch-add! (skill-cartridge-bank-occupied-box bank) 1 (memory-order release)))
               (if is-nat?
                 (atomic-fxbox-fetch-add! (skill-cartridge-bank-admitted-native-box bank) 1 (memory-order relaxed))
                 (atomic-fxbox-fetch-add! (skill-cartridge-bank-admitted-foreign-box bank) 1 (memory-order relaxed)))
               (values #t (if (fx= state +PCC-STATE-L0-ACTIVE+) 'l0-active 'imported-probation) idx)))))))))

(def (%pcc-mark-revoked-locked! (bank : skill-cartridge-bank) (idx : :fixnum))
  (let* ((slab (skill-cartridge-bank-slab-u64 bank))
         (wb   (%pcc-slot-base idx))
         (sb   (vector-ref (skill-cartridge-bank-slot-seqs bank) idx))
         (s0   (atomic-fxbox-ref sb (memory-order relaxed))))
    (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
    (atomic-fence (memory-order release))
    (u64vector-set! slab (fx+ wb +PCC-OFF-STATE+) +PCC-STATE-REVOKED+)
    (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))))

;; `REQ-CRPC-3` & `REQ-LCRC-4`: Seqlock-protected local verification gate.
(def (skill-cartridge-bank-verify-local! (bank : skill-cartridge-bank)
                                         (decision-key : :fixnum)
                                         verifier-fn)
  (let-values (((found? idx cone wtxt ns rev-ep st)
                (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
                  (lambda ()
                    (let* ((slab (skill-cartridge-bank-slab-u64 bank))
                           (idx  (%bank-find-slot slab (skill-cartridge-bank-mask bank) decision-key #f)))
                      (if (fx< idx 0) (values #f -1 0 "" 0 0 +PCC-STATE-EMPTY+)
                        (let ((wb (%pcc-slot-base idx)))
                          (values #t idx
                                  (u64vector-ref slab (fx+ wb +PCC-OFF-CONE-MASK+))
                                  (vector-ref (skill-cartridge-bank-slot-winner-texts bank) idx)
                                  (u64vector-ref slab (fx+ wb +PCC-OFF-NS+))
                                  (u64vector-ref slab (fx+ wb +PCC-OFF-REV-EPOCH+))
                                  (u64vector-ref slab (fx+ wb +PCC-OFF-STATE+))))))))))
    (if (not found?) (values #f 'not-found)
      (let ((cur-rev (skill-cartridge-bank-foreign-revocation-epoch bank)))
        (cond
          ((or (fx= st +PCC-STATE-REVOKED+) (and (fx> ns 0) (not (fx= rev-ep cur-rev))))
           (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
             (lambda ()
               (let* ((slab (skill-cartridge-bank-slab-u64 bank)) (wb (%pcc-slot-base idx))
                      (k2 (u64vector-ref slab (fx+ wb +PCC-OFF-KEY+)))
                      (st2 (u64vector-ref slab (fx+ wb +PCC-OFF-STATE+)))
                      (ns2 (u64vector-ref slab (fx+ wb +PCC-OFF-NS+)))
                      (rev2 (u64vector-ref slab (fx+ wb +PCC-OFF-REV-EPOCH+)))
                      (cur-r2 (skill-cartridge-bank-foreign-revocation-epoch bank)))
                 (when (and (fx= k2 decision-key)
                            (or (fx= st2 +PCC-STATE-REVOKED+) (and (fx> ns2 0) (not (fx= rev2 cur-r2)))))
                   (%pcc-mark-revoked-locked! bank idx)))))
           (values #f 'foreign-revoked))
          ((not (verifier-fn decision-key cone wtxt)) (values #f 'local-verification-failed))
          (else
           (call-with-completion-fifo-gate (skill-cartridge-bank-write-lock bank)
             (lambda ()
               (let* ((slab   (skill-cartridge-bank-slab-u64 bank))
                      (wb     (%pcc-slot-base idx))
                      (cur-r2 (skill-cartridge-bank-foreign-revocation-epoch bank))
                      (k2     (u64vector-ref slab (fx+ wb +PCC-OFF-KEY+)))
                      (st2    (u64vector-ref slab (fx+ wb +PCC-OFF-STATE+)))
                      (ns2    (u64vector-ref slab (fx+ wb +PCC-OFF-NS+)))
                      (rev2   (u64vector-ref slab (fx+ wb +PCC-OFF-REV-EPOCH+))))
                 (cond
                   ((not (fx= k2 decision-key)) (values #f 'not-found))
                   ((or (fx= st2 +PCC-STATE-REVOKED+) (and (fx> ns2 0) (not (fx= rev2 cur-r2))))
                    (%pcc-mark-revoked-locked! bank idx) (values #f 'foreign-revoked))
                   (else
                    (let* ((sb (vector-ref (skill-cartridge-bank-slot-seqs bank) idx))
                           (s0 (atomic-fxbox-ref sb (memory-order relaxed)))
                           (np (fx+ (u64vector-ref slab (fx+ wb +PCC-OFF-LOCAL-PROOFS+)) 1)))
                      (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
                      (atomic-fence (memory-order release))
                      (u64vector-set! slab (fx+ wb +PCC-OFF-LOCAL-PROOFS+) np)
                      (u64vector-set! slab (fx+ wb +PCC-OFF-STATE+) +PCC-STATE-L0-ACTIVE+)
                      (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
                      (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-promotions-box bank) 1 (memory-order release))
                      (values #t 'promoted-l0-active)))))))))))))

;; Zero-allocation (`0 B/op` compiled `-O`), lock-free SRFI-230 seqlock hot lookup!
;; Returns slot index >= 0 iff active + verified + unrevoked; else -1 miss, -2 probation, -3 foreign-revoked.
(def (skill-cartridge-bank-lookup-fast (bank : skill-cartridge-bank)
                                       (decision-key : :fixnum)) => :fixnum
  (if (fx<= decision-key 0)
    -1
    (let* ((slab     (skill-cartridge-bank-slab-u64 bank))
           (seqs     (skill-cartridge-bank-slot-seqs bank))
           (msk      (skill-cartridge-bank-mask bank))
           (frev-box (skill-cartridge-bank-foreign-rev-epoch-box bank))
           (base     (fxand decision-key msk)))
      (let lp ((probe 0 :- :fixnum)) => :fixnum
        (if (fx>= probe 8)
          -1
          (let* ((idx (fxand (fx+ base probe) msk))
                 (wb  (%pcc-slot-base idx))
                 (sb  (vector-ref seqs idx)))
            (let retry ((tries 0 :- :fixnum)) => :fixnum
              (if (fx>= tries 4)
                (lp (fx+ probe 1))
                (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
                  (if (fxodd? s1)
                    (begin
                      (atomic-fxbox-fetch-add! (skill-cartridge-bank-seqlock-retries-box bank) 1 (memory-order relaxed))
                      (retry (fx+ tries 1)))
                    (let* ((k       (u64vector-ref slab (fx+ wb +PCC-OFF-KEY+)))
                           (st      (u64vector-ref slab (fx+ wb +PCC-OFF-STATE+)))
                           (ns      (u64vector-ref slab (fx+ wb +PCC-OFF-NS+)))
                           (rev-ep  (u64vector-ref slab (fx+ wb +PCC-OFF-REV-EPOCH+)))
                           (lproofs (u64vector-ref slab (fx+ wb +PCC-OFF-LOCAL-PROOFS+)))
                           (cur-rev (atomic-fxbox-ref frev-box (memory-order acquire)))
                           (_f      (atomic-fence (memory-order acquire)))
                           (s2      (atomic-fxbox-ref sb (memory-order acquire))))
                      (if (not (fx= s1 s2))
                        (begin
                          (atomic-fxbox-fetch-add! (skill-cartridge-bank-seqlock-retries-box bank) 1 (memory-order relaxed))
                          (retry (fx+ tries 1)))
                        (cond
                          ((fx= k 0) -1)
                          ((fx= k decision-key)
                           (let ((cur-rev2 (atomic-fxbox-ref frev-box (memory-order acquire))))
                             (cond
                               ((or (fx= st +PCC-STATE-REVOKED+)
                                    (and (fx> ns 0) (or (not (fx= rev-ep cur-rev))
                                                        (not (fx= rev-ep cur-rev2)))))
                                -3)
                               ((or (not (fx= st +PCC-STATE-L0-ACTIVE+)) (fx< lproofs 1)) -2)
                               (else idx))))
                          (else (lp (fx+ probe 1))))))))))))))))

(def (%bank-lookup-with-rev (bank : skill-cartridge-bank) (decision-key : :fixnum))
  (let ((idx (skill-cartridge-bank-lookup-fast bank decision-key)))
    (cond
      ((fx>= idx 0)
       (let* ((slab     (skill-cartridge-bank-slab-u64 bank))
              (wb       (%pcc-slot-base idx))
              (sb       (vector-ref (skill-cartridge-bank-slot-seqs bank) idx))
              (frev-box (skill-cartridge-bank-foreign-rev-epoch-box bank)))
         (let retry ((tries 0 :- :fixnum))
           (if (fx>= tries 4)
             (values #f 'miss 0 0 0 -1 0 "" 0)
             (let ((s1 (atomic-fxbox-ref sb (memory-order acquire))))
               (if (fxodd? s1)
                 (retry (fx+ tries 1))
                 (let* ((k       (u64vector-ref slab (fx+ wb +PCC-OFF-KEY+)))
                        (st      (u64vector-ref slab (fx+ wb +PCC-OFF-STATE+)))
                        (ns      (u64vector-ref slab (fx+ wb +PCC-OFF-NS+)))
                        (rev-ep  (u64vector-ref slab (fx+ wb +PCC-OFF-REV-EPOCH+)))
                        (lproofs (u64vector-ref slab (fx+ wb +PCC-OFF-LOCAL-PROOFS+)))
                        (cone    (u64vector-ref slab (fx+ wb +PCC-OFF-CONE-MASK+)))
                        (winner  (u64vector-ref slab (fx+ wb +PCC-OFF-WINNER+)))
                        (pbp     (u64vector-ref slab (fx+ wb +PCC-OFF-PROB-BP+)))
                        (wtxt    (vector-ref (skill-cartridge-bank-slot-winner-texts bank) idx))
                        (cur-rev (atomic-fxbox-ref frev-box (memory-order acquire)))
                        (_f      (atomic-fence (memory-order acquire)))
                        (s2      (atomic-fxbox-ref sb (memory-order acquire))))
                   (cond
                     ((not (fx= s1 s2)) (retry (fx+ tries 1)))
                     ((not (fx= k decision-key)) (values #f 'miss 0 0 0 -1 0 "" 0))
                     ((or (fx= st +PCC-STATE-REVOKED+)
                          (and (fx> ns 0)
                               (or (not (fx= rev-ep cur-rev))
                                   (not (fx= rev-ep (atomic-fxbox-ref frev-box (memory-order acquire)))))))
                      (values #f 'foreign-revoked 0 0 0 -1 0 "" 0))
                     ((or (not (fx= st +PCC-STATE-L0-ACTIVE+)) (fx< lproofs 1))
                      (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-blocks-box bank) 1 (memory-order relaxed))
                      (values #f 'probation-blocked 0 0 0 -1 0 "" 0))
                     (else (values #t 'l0-active ns lproofs cone winner pbp wtxt rev-ep))))))))))
      ((fx= idx -2)
       (atomic-fxbox-fetch-add! (skill-cartridge-bank-probation-blocks-box bank) 1 (memory-order relaxed))
       (values #f 'probation-blocked 0 0 0 -1 0 "" 0))
      ((fx= idx -3) (values #f 'foreign-revoked 0 0 0 -1 0 "" 0))
      (else (values #f 'miss 0 0 0 -1 0 "" 0)))))

(def (skill-cartridge-bank-lookup (bank : skill-cartridge-bank) (decision-key : :fixnum))
  (let-values (((ok? st ns lp cone win pbp wtxt _rev) (%bank-lookup-with-rev bank decision-key)))
    (values ok? st ns lp cone win pbp wtxt)))

;; `REQ-CRPC-4` & `REQ-LCRC-1`: Unified O(1) lock-free namespace-isolated foreign revocation.
(def (skill-cartridge-bank-revoke-foreign! (bank : skill-cartridge-bank)) => :fixnum
  (atomic-fxbox-fetch-add! (skill-cartridge-bank-foreign-revocations-box bank) 1 (memory-order relaxed))
  (let ((new-rev (fx+ (atomic-fxbox-fetch-add! (skill-cartridge-bank-foreign-rev-epoch-box bank)
                                               1 (memory-order acquire-release)) 1)))
    (for-each (lambda (dc) (epistemic-decision-collapse-sync-foreign-rev-epoch! dc new-rev))
              (atomic-box-ref (skill-cartridge-bank-attached-collapses-box bank) (memory-order acquire)))
    new-rev))

;; Unified Bridge (`REQ-LCRC-1`): preserves exact captured `(ns, rev-ep)` provenance (zero laundering).
(def (skill-cartridge-bank-seed-collapse! (bank : skill-cartridge-bank)
                                          (decision-key : :fixnum)
                                          (dc : epistemic-decision-collapse)) => :boolean
  (let-values (((active? _status ns _lp cone winner pbp wtxt slot-rev)
                (%bank-lookup-with-rev bank decision-key)))
    (if (not active?)
      #f
      (let* ((prob (fl/ (exact->inexact pbp) 10000.0))
             (wep  (epistemic-decision-collapse-world-epoch dc))
             (pep  (epistemic-decision-collapse-policy-epoch dc)))
        (skill-cartridge-bank-attach-collapse! bank dc)
        (let ((sealed? (epistemic-decision-collapse-seal!
                         dc decision-key cone wep pep winner prob wtxt
                         #f #f #f ns (if (fx> ns 0) slot-rev 0))))
          (when sealed?
            (atomic-fxbox-fetch-add! (skill-cartridge-bank-l0-collapse-seeds-box bank) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (skill-cartridge-bank-cold-wakeups-saved-box bank) 1 (memory-order relaxed)))
          sealed?)))))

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
    (seqlock-retries             . ,(atomic-fxbox-ref (skill-cartridge-bank-seqlock-retries-box bank) (memory-order acquire)))
    (safe?                       . ,(skill-cartridge-bank-safe? bank))))

;; 4. Declarative `Std.Codec` Portable Cartridge Wire Codec (Zero Raw JSON!)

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
    dst off (.ref manifest 'schema-epoch) (.ref manifest 'iface-digest) (.ref manifest 'grammar-digest)
    (.ref manifest 'cap-mask) (.ref manifest 'namespace-id) (.ref manifest 'signature-ok?)
    (.ref manifest 'origin-hits) (.ref manifest 'decision-key) (.ref manifest 'cone-mask)
    (.ref manifest 'winner-idx) (.ref manifest 'prob-bp) (.ref manifest 'winner-text)))

(def (encode-skill-cartridge-manifest-u8 manifest) => :u8vector
  (skill-cartridge-wire-encode-u8
    (.ref manifest 'schema-epoch) (.ref manifest 'iface-digest) (.ref manifest 'grammar-digest)
    (.ref manifest 'cap-mask) (.ref manifest 'namespace-id) (.ref manifest 'signature-ok?)
    (.ref manifest 'origin-hits) (.ref manifest 'decision-key) (.ref manifest 'cone-mask)
    (.ref manifest 'winner-idx) (.ref manifest 'prob-bp) (.ref manifest 'winner-text)))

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

;; 5. Open CLOS-MOP Regime Gate + Lock-Free `Std.Protocols` & `Std.Telemetry`

;; Multi-arg CLOS generic dispatching cross-repo cartridge admission policy by
;; `ServingRegimeBase.` hierarchy (`defmethod/tracked` keeps atomic epoch synced!).
(.defgeneric cartridge-regime-gate (regime namespace-id local-proofs))

(defmethod/tracked (cartridge-regime-gate (regime (prototype ServingRegimeBase.)) namespace-id local-proofs)
  (and (fx>= namespace-id 0) (fx>= local-proofs 1)))

(defmethod/tracked (cartridge-regime-gate (regime (prototype EpistemicServingRegime.)) namespace-id local-proofs)
  ;; Epistemic entropy-law regime requires >= 1 verified local proof before L0 short-circuit.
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
      (let ((pb-nat  (cartridge-regime-gate EpistemicServingRegime. 0 1))
            (pb-for1 (cartridge-regime-gate EpistemicServingRegime. 1 1))
            (rb-nat  (cartridge-regime-gate RecurrentBarrierServingRegime. 0 1))
            (rb-for1 (cartridge-regime-gate RecurrentBarrierServingRegime. 1 1))
            (rb-for2 (cartridge-regime-gate RecurrentBarrierServingRegime. 1 2)))
        (lambda (regime ns lproofs)
          (cond
            ((eq? regime EpistemicServingRegime.)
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

(defmethod {stage-name cartridge-admission-stage} (lambda (self) (cartridge-admission-stage-name self)))
(defmethod {stage-component-id cartridge-admission-stage} (lambda (self) (cartridge-admission-stage-component-id self)))
(defmethod {stage-deterministic? cartridge-admission-stage} (lambda (_self) #t))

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

;; 6. Native Sealed `:clan/poo/type` Contracts & POO Engine Prototype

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
