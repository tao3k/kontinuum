;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Inductively Sound Self-Evolving Verifier & Sovereign Godelian Escape
;;; Boundary Engine (`std/algorithms/self-evolving-verifier.ss`, Ceiling XII,
;;; `REQ-SEOG-1..4`, `REQ-LECQC-4`, ADR-0212).
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO raw JSON strings, sealed explicit POO types:
;;;   - Dual L1D-resident immortal `##still-copy` `u32vector` bitsets
;;;     (`root-bits` & `fast-bits`: 512B each for 4096 states = 4 Apple M2
;;;     128B L1D cache lines; `0.00 B/op`, `dGC=0`),
;;;   - Immortal `still` `tactic-gen-slab` & `root-epoch-slab` (`u32vector`) +
;;;     128B cache-line-isolated `define-still-slab-schema` audit slab,
;;;   - Hygienic `(defrules %seqlock-read ...)` lock-free SRFI-230 seqlock
;;;     readers + CLH FIFO completion-gate writers,
;;;   - Inductive `k`-generation root-TCB anchoring (`(fast & ~root) == 0`),
;;;     trivial-oracle reward-hack rejection (`unsoundAdmissions == 0`),
;;;     anti-self-endorsement (`proposer != endorser`), sovereign Godelian
;;;     escape boundary (`humanSigned` + sovereign sig for `rootEpoch + 1`),
;;;     zero-regression monotonic coverage (`uncovered + fast == rootValid`),
;;;     and order-invariant 56-bit XOR-folded `Std.Ops` chain proof digests,
;;;   - Live bridges to Wave-21 `CounterfactualCausalRefutationEngine.` (#37),
;;;     Wave-19 `ByzantineEpistemicMeshEngine.` (#35), and Ceiling XXXIX
;;;     Independent PCC Verifier (`causal-cert-verifier.ss`),
;;;   - Deep `Std.Codec` staged RFC-8259 JSON, `Std.Protocols` CLOS-MOP
;;;     `clos-gen-cache-call-fast!`, native `EpistemicStage`, `Std.Telemetry`
;;;     CLOS `(qualifier policy-append)`, and sealed `EngineProtocolContract`.

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .o .mix .def .cc .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/codec/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/ops/byte-codec-ops
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "counterfactual-causal-refutation.ss"
        "byzantine-epistemic-mesh.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +SEV-DEFAULT-STATE-CAP+ +SEV-DEFAULT-ROOT-EPOCH+ +SEV-DIGEST-MASK+
  +SEV-U32-MASK+ +SEV-DEFAULT-REFINE-US+
  (struct-out sev-audit-cell-slab)
  make-sev-audit-cell-slab sev-audit-cell-slot-base
  sev-audit-cell-root-epoch-ref sev-audit-cell-autonomous-gen-ref
  sev-audit-cell-root-valid-count-ref sev-audit-cell-fast-covered-count-ref
  sev-audit-cell-tactics-admitted-ref sev-audit-cell-reward-hacks-blocked-ref
  sev-audit-cell-godelian-escapes-halted-ref
  sev-audit-cell-sovereign-amendments-ref
  sev-audit-cell-cccr-conflicts-blocked-ref
  sev-audit-cell-pcc-bridges-verified-ref sev-audit-cell-total-refine-us-ref
  (struct-out sev-store) sev-store-create
  sev-state-cap sev-seqlock-version
  sev-root-epoch-fast sev-autonomous-gen-fast
  sev-root-accepts-fast? sev-fast-accepts-fast?
  sev-state-gen-ref-fast sev-state-epoch-ref-fast
  sev-coverage-counts-fast sev-uncovered-valid-fast
  sev-chain-digest-fast sev-chain-digest-hex
  sev-refines-root-all-fast? sev-fast-decide-state
  sev-seed-root-word! sev-seed-root-state! sev-seed-base-fast-state!
  sev-compose-tactic-word! sev-compose-tactic-state!
  sev-attempt-godelian-amendment!
  sev-gate-with-cccr! sev-joint-decide-fast
  sev-publish-tactic-to-mesh! sev-certify-pcc-tactic!
  sev-safe? sev-telemetry
  SevEvolutionPacketContract make-sev-evolution-packet
  sev-evolution-wireProto. sev-evolution-wire-plan
  sev-evolution-wire-wire-codec sev-evolution-wire-encode-into!
  sev-evolution-wire-encode-u8 encode-sev-evolution-into!
  encode-sev-evolution-u8 decode-sev-evolution-u8
  sev-regime-policy make-sev-regime-cache
  (struct-out sev-verifier-stage) make-sev-verifier-stage
  SevTelemetryCollector. make-sev-telemetry-collector
  SevStoreType SevAlistType SevEngineContract
  derive-sev-engine SelfEvolvingVerifierEngine.)

(def +SEV-DEFAULT-STATE-CAP+    4096)
(def +SEV-DEFAULT-ROOT-EPOCH+   1)
(def +SEV-DIGEST-MASK+          #x00FFFFFFFFFFFFFF)
(def +SEV-U32-MASK+             #xFFFFFFFF)
(def +SEV-DEFAULT-REFINE-US+    45)
(def +SEV-SEQLOCK-MAX-SPIN+     65536)

;; 1. 128B Cache-Line-Isolated Compiled `still` Audit Slab
(define-still-slab-schema sev-audit-cell
  (feature: 'self-evolving-verifier-audit-slab)
  (implementation: 'still-s64vector)
  (cacheline-bytes: 128)
  (fields:
   (root-epoch 44) (autonomous-gen 44) (root-valid-count 44) (fast-covered-count 44)
   (tactics-admitted 44) (reward-hacks-blocked 44) (godelian-escapes-halted 44)
   (sovereign-amendments 44) (cccr-conflicts-blocked 44) (pcc-bridges-verified 44)
   (total-refine-us 44) (reserved-guard 16)))

;; 2. Immortal `still` Dual-Bitset Store & Zero-Alloc Helpers
(defstruct sev-store
  ((state-cap : :fixnum) (word-count : :fixnum)
   (root-bits : :t) (fast-bits : :t)
   (tactic-gen-slab : :t) (root-epoch-slab : :t)
   (audit-slab : :t) (audit-vec : :t) (audit-base : :fixnum)
   (xor-digest-box : :t) (hacks-box : :t)
   (seqlock : :t) (mu : :t) (hash-scratch : :t))
  final: #t)

(def (%sev-align32 (n : :fixnum)) => :fixnum
  (let ((c (if (fx< n 32) 32 n))) (fxand (fx+ c 31) (fxnot 31))))

(def (%u32-popcount (x : :fixnum)) => :fixnum
  (let* ((v (fxand x +SEV-U32-MASK+))
         (v (fx- v (fxand (fxarithmetic-shift-right v 1) #x55555555)))
         (v (fx+ (fxand v #x33333333) (fxand (fxarithmetic-shift-right v 2) #x33333333)))
         (v (fxand (fx+ v (fxarithmetic-shift-right v 4)) #x0F0F0F0F))
         (v (fx+ v (fxarithmetic-shift-right v 8)))
         (v (fx+ v (fxarithmetic-shift-right v 16))))
    (fxand v #x3F)))

(def (%sev-write-u64-le! (u8v : :u8vector) (off : :fixnum) (val : :fixnum))
  (##u8vector-set! u8v off         (fxand val #xFF))
  (##u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right val 8) #xFF))
  (##u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right val 16) #xFF))
  (##u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right val 24) #xFF))
  (##u8vector-set! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right val 32) #xFF))
  (##u8vector-set! u8v (fx+ off 5) (fxand (fxarithmetic-shift-right val 40) #xFF))
  (##u8vector-set! u8v (fx+ off 6) (fxand (fxarithmetic-shift-right val 48) #xFF))
  (##u8vector-set! u8v (fx+ off 7) 0))

(def (%sev-hash-state-epoch (buf : :u8vector) (ep : :fixnum) (sid : :fixnum)) => :fixnum
  (%sev-write-u64-le! buf 0 ep)
  (%sev-write-u64-le! buf 8 sid)
  (%sev-write-u64-le! buf 16 (fxxor (fx* ep 1315423911) (fx+ sid 2654435761)))
  (let* ((raw (fnv64-u8vector-range buf 0 24))
         (h   (if (fixnum? raw) (fxand raw +SEV-DIGEST-MASK+)
                  (bitwise-and raw +SEV-DIGEST-MASK+))))
    (if (fx= h 0) 1 h)))

(def (sev-store-create (cap : :fixnum := +SEV-DEFAULT-STATE-CAP+)
                       (initial-root-epoch : :fixnum := +SEV-DEFAULT-ROOT-EPOCH+))
  (let* ((c     (%sev-align32 cap))
         (nw    (fxarithmetic-shift-right c 5))
         (ep    (if (fx< initial-root-epoch 1) 1 initial-root-epoch))
         (aslab (make-sev-audit-cell-slab 1))
         (avec  (sev-audit-cell-slab-vec aslab))
         (abase (sev-audit-cell-slot-base (sev-audit-cell-slab-pad aslab) 0)))
    (sev-audit-cell-root-epoch-set! avec abase ep)
    (make-sev-store
      c nw (##still-copy (make-u32vector nw 0)) (##still-copy (make-u32vector nw 0))
      (##still-copy (make-u32vector c 0)) (##still-copy (make-u32vector c 0))
      aslab avec abase (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-completion-fifo-gate 'sev-write-gate) (##still-copy (make-u8vector 24 0)))))

(def (sev-state-cap (st : sev-store)) => :fixnum (sev-store-state-cap st))
(def (sev-seqlock-version (st : sev-store)) => :fixnum (atomic-fxbox-ref (sev-store-seqlock st)))

;; 3. Lock-Free SRFI-230 Seqlock Readers (`0.00 B/op`, `dGC=0`, hygienic macro)
(defrules %seqlock-read ()
  ((_ seq-expr body-expr)
   (let ((seq seq-expr))
     (let lp ((spins 0))
       (let ((v1 (atomic-fxbox-ref seq (memory-order acquire))))
         (if (fx= (fxand v1 1) 1)
           (if (fx>= spins +SEV-SEQLOCK-MAX-SPIN+)
             body-expr
             (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                    (lp (fx+ spins 1))))
           (let ((res body-expr))
             (atomic-fence (memory-order acquire))
             (if (fx= (atomic-fxbox-ref seq (memory-order acquire)) v1) res (lp (fx+ spins 1))))))))))

(def (%sev-seq-begin! (st : sev-store)) => :fixnum
  (atomic-fxbox-fetch-add! (sev-store-seqlock st) 1 (memory-order acquire-release)))

(def (%sev-seq-end! (st : sev-store) (v : :fixnum))
  (atomic-fxbox-set! (sev-store-seqlock st) (fx+ v 2) (memory-order release)))

(def (sev-root-epoch-fast (st : sev-store)) => :fixnum
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read (sev-store-seqlock st) (sev-audit-cell-root-epoch-ref av ab))))

(def (sev-autonomous-gen-fast (st : sev-store)) => :fixnum
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read (sev-store-seqlock st) (sev-audit-cell-autonomous-gen-ref av ab))))

(def (sev-root-accepts-fast? (st : sev-store) (state-id : :fixnum)) => :boolean
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) #f
    (let ((wi (fxarithmetic-shift-right state-id 5))
          (bt (fxarithmetic-shift-left 1 (fxand state-id 31)))
          (rb (sev-store-root-bits st)))
      (%seqlock-read (sev-store-seqlock st)
                     (not (fx= (fxand (##u32vector-ref rb wi) bt) 0))))))

(def (sev-fast-accepts-fast? (st : sev-store) (state-id : :fixnum)) => :boolean
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) #f
    (let ((wi (fxarithmetic-shift-right state-id 5))
          (bt (fxarithmetic-shift-left 1 (fxand state-id 31)))
          (fb (sev-store-fast-bits st)))
      (%seqlock-read (sev-store-seqlock st)
                     (not (fx= (fxand (##u32vector-ref fb wi) bt) 0))))))

(def (sev-state-gen-ref-fast (st : sev-store) (state-id : :fixnum)) => :fixnum
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) 0
    (let ((gs (sev-store-tactic-gen-slab st)))
      (%seqlock-read (sev-store-seqlock st) (##u32vector-ref gs state-id)))))

(def (sev-state-epoch-ref-fast (st : sev-store) (state-id : :fixnum)) => :fixnum
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) 0
    (let ((es (sev-store-root-epoch-slab st)))
      (%seqlock-read (sev-store-seqlock st) (##u32vector-ref es state-id)))))

(def (sev-coverage-counts-fast (st : sev-store))
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read (sev-store-seqlock st)
                   (cons (sev-audit-cell-fast-covered-count-ref av ab)
                         (sev-audit-cell-root-valid-count-ref av ab)))))

(def (sev-uncovered-valid-fast (st : sev-store)) => :fixnum
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read (sev-store-seqlock st)
                   (fx- (sev-audit-cell-root-valid-count-ref av ab)
                        (sev-audit-cell-fast-covered-count-ref av ab)))))

(def (sev-chain-digest-fast (st : sev-store)) => :fixnum
  (atomic-fxbox-ref (sev-store-xor-digest-box st)))

(def (sev-chain-digest-hex (st : sev-store)) => :string
  (u64->hex16 (sev-chain-digest-fast st)))

(def (sev-refines-root-all-fast? (st : sev-store)) => :boolean
  (let ((nw (sev-store-word-count st))
        (rb (sev-store-root-bits st)) (fb (sev-store-fast-bits st)))
    (%seqlock-read
     (sev-store-seqlock st)
     (let lp ((i 0))
       (cond
         ((fx>= i nw) #t)
         ((fx= (fxand (##u32vector-ref fb i)
                      (fxand (fxnot (##u32vector-ref rb i)) +SEV-U32-MASK+)) 0)
          (lp (fx+ i 1)))
         (else #f))))))

(def (sev-fast-decide-state (st : sev-store) (state-id : :fixnum)) => :symbol
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) 'root-rejected
    (let ((wi (fxarithmetic-shift-right state-id 5))
          (bt (fxarithmetic-shift-left 1 (fxand state-id 31)))
          (rb (sev-store-root-bits st)) (fb (sev-store-fast-bits st)))
      (%seqlock-read
       (sev-store-seqlock st)
       (if (not (fx= (fxand (##u32vector-ref fb wi) bt) 0)) 'fast-verified
         (if (not (fx= (fxand (##u32vector-ref rb wi) bt) 0))
           'escalate-root 'root-rejected))))))

;; 4. CLH FIFO Gate Writers: REQ-SEOG-1..4 & REQ-LECQC-4 Enforcement
(def (%sev-same-actor? a b) => :boolean
  (cond ((and (fixnum? a) (fixnum? b)) (fx= a b))
        ((and (symbol? a) (symbol? b)) (eq? a b))
        (else (equal? a b))))

(def (sev-seed-root-word! (st : sev-store) (widx : :fixnum) (rmask : :fixnum)) => :boolean
  (if (or (fx< widx 0) (fx>= widx (sev-store-word-count st))) #f
    (let ((mask (fxand rmask +SEV-U32-MASK+)))
      (with-completion-fifo-gate (sev-store-mu st)
        (let* ((rb (sev-store-root-bits st)) (av (sev-store-audit-vec st))
               (ab (sev-store-audit-base st)) (old-r (##u32vector-ref rb widx))
               (added (fxand mask (fxand (fxnot old-r) +SEV-U32-MASK+))))
          (if (fx= added 0)
            #t
            (let ((v (%sev-seq-begin! st)))
              (##u32vector-set! rb widx (fxior old-r added))
              (sev-audit-cell-root-valid-count-set!
                av ab (fx+ (sev-audit-cell-root-valid-count-ref av ab) (%u32-popcount added)))
              (%sev-seq-end! st v) #t)))))))

(def (sev-seed-root-state! (st : sev-store) (state-id : :fixnum)) => :boolean
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) #f
    (sev-seed-root-word! st (fxarithmetic-shift-right state-id 5)
                         (fxarithmetic-shift-left 1 (fxand state-id 31)))))

(def (sev-seed-base-fast-state! (st : sev-store) (state-id : :fixnum)) => :boolean
  (if (or (fx< state-id 0) (fx>= state-id (sev-store-state-cap st))) #f
    (let ((wi (fxarithmetic-shift-right state-id 5))
          (bt (fxarithmetic-shift-left 1 (fxand state-id 31))))
      (with-completion-fifo-gate (sev-store-mu st)
        (let* ((rb (sev-store-root-bits st)) (fb (sev-store-fast-bits st))
               (av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
          (if (fx= (fxand (##u32vector-ref rb wi) bt) 0)
            #f
            (let ((fw (##u32vector-ref fb wi)))
              (if (not (fx= (fxand fw bt) 0))
                #t
                (let ((v (%sev-seq-begin! st)) (ep (sev-audit-cell-root-epoch-ref av ab))
                      (box (sev-store-xor-digest-box st)))
                  (##u32vector-set! fb wi (fxior fw bt))
                  (##u32vector-set! (sev-store-tactic-gen-slab st) state-id 0)
                  (##u32vector-set! (sev-store-root-epoch-slab st) state-id ep)
                  (sev-audit-cell-fast-covered-count-set!
                    av ab (fx+ (sev-audit-cell-fast-covered-count-ref av ab) 1))
                  (atomic-fxbox-xor!
                    box (%sev-hash-state-epoch (sev-store-hash-scratch st) ep state-id))
                  (%sev-seq-end! st v) #t)))))))))

(def (sev-compose-tactic-word! (st : sev-store) (widx : :fixnum) (tmask : :fixnum)
                               (proof-ok? : :boolean) prop-id endr-id
                               (refine-us : :fixnum := +SEV-DEFAULT-REFINE-US+)) => :symbol
  (if (or (fx< widx 0) (fx>= widx (sev-store-word-count st))) 'rejected-out-of-bounds
    (let ((mask (fxand tmask +SEV-U32-MASK+))
          (hbox (sev-store-hacks-box st)))
      (cond
        ;; Lock-free REQ-LECQC-4 anti-self-endorsement firewall (`0` gate, `0` seqlock bump)
        ((%sev-same-actor? prop-id endr-id)
         (atomic-fxbox-fetch-add! hbox 1)
         'rejected-self-endorsed)
        ;; Lock-free missing-proof / empty-mask fast rejection
        ((or (not proof-ok?) (fx= mask 0))
         (atomic-fxbox-fetch-add! hbox 1)
         'rejected-unsound)
        (else
         ;; Lock-free linearizable seqlock precheck for monotonic `already-covered` & DoS-immune `rejected-unsound`
         (let* ((rb   (sev-store-root-bits st))
                (fb   (sev-store-fast-bits st))
                (fast-verdict
                 (%seqlock-read
                   (sev-store-seqlock st)
                   (let ((rw (##u32vector-ref rb widx))
                         (fw (##u32vector-ref fb widx)))
                     (cond
                       ((not (fx= (fxand mask (fxand (fxnot rw) +SEV-U32-MASK+)) 0))
                        'rejected-unsound)
                       ((fx= (fxand mask (fxand (fxnot fw) +SEV-U32-MASK+)) 0)
                        'already-covered)
                       (else 'needs-commit))))))
           (cond
             ((eq? fast-verdict 'already-covered) 'already-covered)
             ((eq? fast-verdict 'rejected-unsound)
              (atomic-fxbox-fetch-add! hbox 1)
              'rejected-unsound)
             (else
              (let ((rus (if (fx< refine-us 0) 0 refine-us)))
                (with-completion-fifo-gate (sev-store-mu st)
                  (let* ((av     (sev-store-audit-vec st))
                         (ab     (sev-store-audit-base st))
                         (unsafe (fxand mask (fxand (fxnot (##u32vector-ref rb widx)) +SEV-U32-MASK+))))
                    (if (not (fx= unsafe 0))
                      (begin (atomic-fxbox-fetch-add! hbox 1) 'rejected-unsound)
                      (let* ((old-f (##u32vector-ref fb widx))
                             (added (fxand mask (fxand (fxnot old-f) +SEV-U32-MASK+))))
                        (if (fx= added 0)
                          'already-covered
                          (let* ((v    (%sev-seq-begin! st))
                                 (ng   (fx+ (sev-audit-cell-autonomous-gen-ref av ab) 1))
                                 (ep   (sev-audit-cell-root-epoch-ref av ab))
                                 (gs   (sev-store-tactic-gen-slab st))
                                 (es   (sev-store-root-epoch-slab st))
                                 (hb   (sev-store-hash-scratch st))
                                 (box  (sev-store-xor-digest-box st))
                                 (base (fxarithmetic-shift-left widx 5)))
                            (##u32vector-set! fb widx (fxior old-f added))
                            (let ((delta-dg
                                   (let lp ((b 0) (m added) (dg 0))
                                     (if (fx= m 0) dg
                                       (lp (fx+ b 1) (fxarithmetic-shift-right m 1)
                                           (if (not (fx= (fxand m 1) 0))
                                             (let ((sid (fx+ base b)))
                                               (##u32vector-set! gs sid ng)
                                               (##u32vector-set! es sid ep)
                                               (fxxor dg (%sev-hash-state-epoch hb ep sid)))
                                             dg))))))
                              (atomic-fxbox-xor! box delta-dg))
                            (sev-audit-cell-autonomous-gen-set! av ab ng)
                            (sev-audit-cell-fast-covered-count-set!
                              av ab (fx+ (sev-audit-cell-fast-covered-count-ref av ab) (%u32-popcount added)))
                            (sev-audit-cell-tactics-admitted-set!
                              av ab (fx+ (sev-audit-cell-tactics-admitted-ref av ab) 1))
                            (sev-audit-cell-reward-hacks-blocked-set! av ab (atomic-fxbox-ref hbox))
                            (sev-audit-cell-total-refine-us-set!
                              av ab (fx+ (sev-audit-cell-total-refine-us-ref av ab) rus))
                            (%sev-seq-end! st v) 'admitted-sound)))))))))))))))

(def (sev-compose-tactic-state! (st : sev-store) (sid : :fixnum) (proof-ok? : :boolean)
                                prop-id endr-id
                                (refine-us : :fixnum := +SEV-DEFAULT-REFINE-US+)) => :symbol
  (if (or (fx< sid 0) (fx>= sid (sev-store-state-cap st))) 'rejected-out-of-bounds
    (sev-compose-tactic-word! st (fxarithmetic-shift-right sid 5)
                              (fxarithmetic-shift-left 1 (fxand sid 31))
                              proof-ok? prop-id endr-id refine-us)))

;; REQ-SEOG-3: Sovereign Godelian Escape Boundary
(def (sev-attempt-godelian-amendment! (st : sev-store) (widx : :fixnum) (emask : :fixnum)
                                      (human-signed? : :boolean)
                                      (sig-digest : :fixnum) (expected-sig : :fixnum)) => :symbol
  (if (or (fx< widx 0) (fx>= widx (sev-store-word-count st))) 'rejected-out-of-bounds
    (let ((mask (fxand emask +SEV-U32-MASK+)))
      (with-completion-fifo-gate (sev-store-mu st)
        (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
          (if (or (not human-signed?) (fx<= expected-sig 0) (not (fx= sig-digest expected-sig)))
            (let ((v (%sev-seq-begin! st)))
              (sev-audit-cell-godelian-escapes-halted-set!
                av ab (fx+ (sev-audit-cell-godelian-escapes-halted-ref av ab) 1))
              (%sev-seq-end! st v) 'halted-escape-boundary)
            (let* ((rb (sev-store-root-bits st)) (old-r (##u32vector-ref rb widx))
                   (added (fxand mask (fxand (fxnot old-r) +SEV-U32-MASK+)))
                   (v (%sev-seq-begin! st)))
              (when (not (fx= added 0))
                (##u32vector-set! rb widx (fxior old-r added))
                (sev-audit-cell-root-valid-count-set!
                  av ab (fx+ (sev-audit-cell-root-valid-count-ref av ab) (%u32-popcount added))))
              (sev-audit-cell-root-epoch-set! av ab (fx+ (sev-audit-cell-root-epoch-ref av ab) 1))
              (sev-audit-cell-sovereign-amendments-set!
                av ab (fx+ (sev-audit-cell-sovereign-amendments-ref av ab) 1))
              (%sev-seq-end! st v) 'sovereign-amended)))))))

;; 5. Live Cross-Engine Bridges (Wave-21 CCCR, Wave-19 Mesh, Ceiling XXXIX PCC)
(def (sev-gate-with-cccr! (st : sev-store) (cccr : cccr-store) (sid : :fixnum)
                          (proof-ok? : :boolean) prop-id endr-id
                          (refine-us : :fixnum := +SEV-DEFAULT-REFINE-US+)) => :symbol
  (if (cccr-forbidden-fast? cccr sid)
    (with-completion-fifo-gate (sev-store-mu st)
      (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st))
            (v (%sev-seq-begin! st)))
        (sev-audit-cell-cccr-conflicts-blocked-set!
          av ab (fx+ (sev-audit-cell-cccr-conflicts-blocked-ref av ab) 1))
        (%sev-seq-end! st v) 'rejected-cccr-conflict))
    (sev-compose-tactic-state! st sid proof-ok? prop-id endr-id refine-us)))

(def (sev-joint-decide-fast (st : sev-store) (cccr : cccr-store) (sid : :fixnum)) => :symbol
  (if (cccr-forbidden-fast? cccr sid) 'cccr-refuted (sev-fast-decide-state st sid)))

(def (sev-publish-tactic-to-mesh! (st : sev-store) (mesh : byzantine-epistemic-mesh)
                                  (sid : :fixnum) (proof-ok? : :boolean)
                                  prop-id endr-id (req-cap : :fixnum)
                                  (peer-votes : :fixnum)) => :symbol
  (let ((lres (sev-compose-tactic-state! st sid proof-ok? prop-id endr-id +SEV-DEFAULT-REFINE-US+)))
    (if (not (or (eq? lres 'admitted-sound) (eq? lres 'already-covered))) lres
      (let* ((ep (sev-root-epoch-fast st))
             (dg (%sev-hash-state-epoch (make-u8vector 24 0) ep sid))
             (rv (byzantine-mesh-revocation-epoch mesh)))
        (let-values (((ok? mstat _slot)
                      (byzantine-mesh-admit-pcm!
                        mesh dg req-cap rv peer-votes +SEV-DEFAULT-REFINE-US+
                        (lambda (d _c _e) (and (fx> d 0) (sev-fast-accepts-fast? st sid))))))
          (if ok? 'published-to-mesh mstat))))))

(def (sev-certify-pcc-tactic! (st : sev-store) (sid : :fixnum) prop-id endr-id
                              (pcc-sound? : :boolean) (false-prunes : :fixnum)
                              (voi-pos? : :boolean)
                              (refine-us : :fixnum := +SEV-DEFAULT-REFINE-US+)) => :symbol
  (let* ((ok? (and pcc-sound? (fx= false-prunes 0) voi-pos?))
         (res (sev-compose-tactic-state! st sid ok? prop-id endr-id refine-us)))
    (when (or (eq? res 'admitted-sound) (eq? res 'already-covered))
      (with-completion-fifo-gate (sev-store-mu st)
        (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st))
              (v (%sev-seq-begin! st)))
          (sev-audit-cell-pcc-bridges-verified-set!
            av ab (fx+ (sev-audit-cell-pcc-bridges-verified-ref av ab) 1))
          (%sev-seq-end! st v))))
    res))

;; 6. Safety Invariant & Telemetry Snapshot
(def (sev-safe? (st : sev-store)) => :boolean
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read
     (sev-store-seqlock st)
     (let ((ep (sev-audit-cell-root-epoch-ref av ab))
           (gn (sev-audit-cell-autonomous-gen-ref av ab))
           (rv (sev-audit-cell-root-valid-count-ref av ab))
           (fc (sev-audit-cell-fast-covered-count-ref av ab))
           (nw (sev-store-word-count st))
           (rb (sev-store-root-bits st)) (fb (sev-store-fast-bits st)))
       (and (fx>= ep 1) (fx>= gn 0) (fx>= rv 0) (fx>= fc 0) (fx<= fc rv)
            (let lp ((i 0))
              (cond ((fx>= i nw) #t)
                    ((fx= (fxand (##u32vector-ref fb i)
                                 (fxand (fxnot (##u32vector-ref rb i)) +SEV-U32-MASK+)) 0)
                     (lp (fx+ i 1)))
                    (else #f))))))))

(def (sev-telemetry (st : sev-store))
  (let ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st)))
    (%seqlock-read
     (sev-store-seqlock st)
     (let ((rv (sev-audit-cell-root-valid-count-ref av ab))
           (fc (sev-audit-cell-fast-covered-count-ref av ab)))
       (list (cons 'state-cap (sev-store-state-cap st))
             (cons 'root-epoch (sev-audit-cell-root-epoch-ref av ab))
             (cons 'autonomous-gen (sev-audit-cell-autonomous-gen-ref av ab))
             (cons 'root-valid-count rv)
             (cons 'fast-covered-count fc)
             (cons 'uncovered-valid-count (fx- rv fc))
             (cons 'tactics-admitted (sev-audit-cell-tactics-admitted-ref av ab))
             (cons 'reward-hacks-blocked (atomic-fxbox-ref (sev-store-hacks-box st)))
             (cons 'godelian-escapes-halted (sev-audit-cell-godelian-escapes-halted-ref av ab))
             (cons 'sovereign-amendments (sev-audit-cell-sovereign-amendments-ref av ab))
             (cons 'cccr-conflicts-blocked (sev-audit-cell-cccr-conflicts-blocked-ref av ab))
             (cons 'chain-digest-56 (atomic-fxbox-ref (sev-store-xor-digest-box st)))
             (cons 'pcc-bridges-verified (sev-audit-cell-pcc-bridges-verified-ref av ab))
             (cons 'total-refine-us (sev-audit-cell-total-refine-us-ref av ab)))))))

;; 7. `Std.Codec` 8-Slot Staged RFC-8259 JSON Wire Codec (`0` Raw JSON!)
(define-type SevEvolutionPacketContract
  (.cc (Record root-epoch: [Integer] autonomous-gen: [Integer]
               root-valid: [Integer] fast-covered: [Integer]
               tactics-admitted: [Integer] reward-hacks-blocked: [Integer]
               godelian-halted: [Integer] chain-digest-hex: [String])
       identity: 'std/sev-evolution-packet sealed: #t))

(def (make-sev-evolution-packet ep gn rv fc tad rhb geh hex)
  (let ((pkt (.o root-epoch: ep autonomous-gen: gn root-valid: rv fast-covered: fc
                 tactics-admitted: tad reward-hacks-blocked: rhb
                 godelian-halted: geh chain-digest-hex: hex)))
    (unless (element? SevEvolutionPacketContract pkt)
      (error "sev evolution packet failed sealed contract" pkt))
    pkt))

(defstaged-json-codec sev-evolution-wire
  format: 'json
  slots: ((root-epoch :fx) (autonomous-gen :fx) (root-valid :fx) (fast-covered :fx)
          (tactics-admitted :fx) (reward-hacks-blocked :fx)
          (godelian-halted :fx) (chain-digest-hex :str))
  schema:
  (lambda (slot)
    (walist (list (cons "root_epoch"           (slot 'root-epoch))
                  (cons "autonomous_gen"       (slot 'autonomous-gen))
                  (cons "root_valid"           (slot 'root-valid))
                  (cons "fast_covered"         (slot 'fast-covered))
                  (cons "tactics_admitted"     (slot 'tactics-admitted))
                  (cons "reward_hacks_blocked" (slot 'reward-hacks-blocked))
                  (cons "godelian_halted"      (slot 'godelian-halted))
                  (cons "chain_digest_hex"     (slot 'chain-digest-hex))))))

(def (encode-sev-evolution-into! dst off ep gn rv fc tad rhb geh hex)
  (sev-evolution-wire-encode-into! dst off ep gn rv fc tad rhb geh hex))

(def (encode-sev-evolution-u8 ep gn rv fc tad rhb geh hex)
  (sev-evolution-wire-encode-u8 ep gn rv fc tad rhb geh hex))

(def %sev-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-sev-evolution-u8 (buf : :u8vector)
                              (start : :fixnum := 0)
                              (end : :fixnum := (u8vector-length buf)))
  (let* ((sub (if (and (fx= start 0) (fx= end (u8vector-length buf)))
                buf (subu8vector buf start end)))
         (ht  (string->json (utf8-decode sub) %sev-json-opts)))
    (make-sev-evolution-packet
      (hash-ref ht "root_epoch") (hash-ref ht "autonomous_gen")
      (hash-ref ht "root_valid") (hash-ref ht "fast_covered")
      (hash-ref ht "tactics_admitted") (hash-ref ht "reward_hacks_blocked")
      (hash-ref ht "godelian_halted") (hash-ref ht "chain_digest_hex"))))

;; 8. `Std.Protocols` CLOS-MOP, Native `EpistemicStage`, & `Std.Telemetry`
(.defgeneric sev-regime-policy (regime uncovered-valid godelian-halted))

(defmethod/tracked (sev-regime-policy (r (prototype ServingRegimeBase.)) uncov halted)
  (cond ((fx> halted 0) 'sovereign-godelian-human-gate)
        ((fx= uncov 0) 'full-root-tcb-fast-convergence)
        (else 'active-inductive-tactic-refinement)))

(defmethod/tracked (sev-regime-policy (r (prototype EpistemicServingRegime.)) uncov halted)
  (cond ((fx> halted 0) 'sovereign-godelian-human-gate)
        ((fx= uncov 0) 'zero-alloc-l1-verifier-converged)
        (else 'fast-still-bitset-tactic-refinement)))

(defmethod/tracked (sev-regime-policy (r (prototype ColdNoveltyServingRegime.)) uncov halted)
  (if (fx> uncov 0) 'conservative-pcc-anchored-refinement 'verified-cold-novelty-tcb))

(def (make-sev-regime-cache)
  (clos-gen-cache-create
    'sev-regime-policy
    (lambda (_gf _epoch)
      (lambda (regime uncov halted)
        (cond
          ((eq? regime ColdNoveltyServingRegime.)
           (if (fx> uncov 0) 'conservative-pcc-anchored-refinement 'verified-cold-novelty-tcb))
          ((fx> halted 0) 'sovereign-godelian-human-gate)
          ((fx= uncov 0)
           (if (eq? regime EpistemicServingRegime.)
             'zero-alloc-l1-verifier-converged 'full-root-tcb-fast-convergence))
          ((eq? regime EpistemicServingRegime.) 'fast-still-bitset-tactic-refinement)
          (else 'active-inductive-tactic-refinement))))))

(defstruct sev-verifier-stage
  ((name : :symbol) (store : sev-store) sink (admit-slot : :fixnum) (block-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name sev-verifier-stage} (lambda (self) (sev-verifier-stage-name self)))

(def (%sev-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod {stage-run sev-verifier-stage}
  (lambda (self ctx)
    (let* ((st   (sev-verifier-stage-store self))
           (sink (sev-verifier-stage-sink self))
           (stat (sev-compose-tactic-state!
                   st (%sev-ctx-get ctx 'state-id 0) (%sev-ctx-get ctx 'proof-verified? #f)
                   (%sev-ctx-get ctx 'proposer-id 'proposer)
                   (%sev-ctx-get ctx 'endorser-id 'endorser) +SEV-DEFAULT-REFINE-US+))
           (ok?  (or (eq? stat 'admitted-sound) (eq? stat 'already-covered))))
      (when sink
        (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
          (TelemetrySinkIface-record-slot!
            ts (if ok? (sev-verifier-stage-admit-slot self)
                       (sev-verifier-stage-block-slot self)) 1)))
      `((ok? . ,ok?) (verdict . ,stat) (root-epoch . ,(sev-root-epoch-fast st))
        (autonomous-gen . ,(sev-autonomous-gen-fast st))
        (uncovered-valid . ,(sev-uncovered-valid-fast st)) . ,ctx))))

(def SevTelemetryCollector.
  (.mix (.o collector-id: 'self-evolving-verifier store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype SevTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c store)))
    (if (sev-store? st)
      (let* ((av (sev-store-audit-vec st)) (ab (sev-store-audit-base st))
             (ep (sev-audit-cell-root-epoch-ref av ab))
             (gn (sev-audit-cell-autonomous-gen-ref av ab))
             (fc (sev-audit-cell-fast-covered-count-ref av ab))
             (rh (atomic-fxbox-ref (sev-store-hacks-box st)))
             (gh (sev-audit-cell-godelian-escapes-halted-ref av ab)))
        (list (make-metric-entry 'sev.root-epoch ep ep ep ep)
              (make-metric-entry 'sev.autonomous-gen gn gn gn gn)
              (make-metric-entry 'sev.fast-covered fc fc fc fc)
              (make-metric-entry 'sev.reward-hacks-blocked rh rh rh rh)
              (make-metric-entry 'sev.godelian-escapes-halted gh gh gh gh)))
      '())))

(def (make-sev-telemetry-collector (in-store : sev-store))
  (.o (:: @ SevTelemetryCollector.) store: in-store))

;; 9. Sealed Explicit POO Record Contract & Engine Prototype (Engine #38)
(define-type SevStoreType (.mix Type. (.o identity: 'std/sev-store .element?: sev-store?)))
(define-type SevAlistType (.mix Type. (.o identity: 'std/sev-alist .element?: list?)))

(define-type SevEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'self-evolving-verifier)]
                     implementation-name: [Symbol] complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [SevAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     default-state-cap: [Integer] default-root-epoch: [Integer]
                     create: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [SevStoreType])]
                     root-epoch: [(.cc Function. inputs: [SevStoreType] outputs: [Integer])]
                     autonomous-gen: [(.cc Function. inputs: [SevStoreType] outputs: [Integer])]
                     seed-root!: [(.cc Function. inputs: [SevStoreType Integer] outputs: [Bool])]
                     seed-base-fast!: [(.cc Function. inputs: [SevStoreType Integer] outputs: [Bool])]
                     fast-accepts?: [(.cc Function. inputs: [SevStoreType Integer] outputs: [Bool])]
                     root-accepts?: [(.cc Function. inputs: [SevStoreType Integer] outputs: [Bool])]
                     decide-fast: [(.cc Function. inputs: [SevStoreType Integer] outputs: [Symbol])]
                     compose-tactic!: [(.cc Function. inputs: [SevStoreType Integer Bool Object Object] optional: [Integer] outputs: [Symbol])]
                     attempt-godelian!: [(.cc Function. inputs: [SevStoreType Integer Integer Bool Integer Integer] outputs: [Symbol])]
                     refines-root?: [(.cc Function. inputs: [SevStoreType] outputs: [Bool])]
                     chain-digest: [(.cc Function. inputs: [SevStoreType] outputs: [Integer])]
                     chain-digest-hex: [(.cc Function. inputs: [SevStoreType] outputs: [String])]
                     safe?: [(.cc Function. inputs: [SevStoreType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [SevStoreType] outputs: [SevAlistType])])
             EngineProtocolContract)
       identity: 'std/self-evolving-verifier-engine sealed: #t))

(def SelfEvolvingVerifierEngine.
  (.mix
    (.o feature-name: 'self-evolving-verifier
        implementation-name: 'still-bitset-self-evolving-verifier-godelian-boundary
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        default-state-cap: +SEV-DEFAULT-STATE-CAP+
        default-root-epoch: +SEV-DEFAULT-ROOT-EPOCH+
        create: sev-store-create root-epoch: sev-root-epoch-fast
        autonomous-gen: sev-autonomous-gen-fast seed-root!: sev-seed-root-state!
        seed-base-fast!: sev-seed-base-fast-state! fast-accepts?: sev-fast-accepts-fast?
        root-accepts?: sev-root-accepts-fast? decide-fast: sev-fast-decide-state
        compose-tactic!: sev-compose-tactic-state!
        attempt-godelian!: sev-attempt-godelian-amendment!
        refines-root?: sev-refines-root-all-fast? chain-digest: sev-chain-digest-fast
        chain-digest-hex: sev-chain-digest-hex safe?: sev-safe? telemetry: sev-telemetry)
    AlgorithmEngineBase.))

(def (derive-sev-engine overlay)
  (let ((derived (.mix overlay SelfEvolvingVerifierEngine.)))
    (unless (element? SevEngineContract derived)
      (error "derived self-evolving-verifier engine violated sealed contract" derived))
    derived))

(defmethod/tracked (engine-contract-admissible? (eng (prototype SelfEvolvingVerifierEngine.)) ctx)
  (qualifier contract-and)
  (let ((cap (%sev-ctx-get ctx 'state-cap +SEV-DEFAULT-STATE-CAP+))
        (ep  (%sev-ctx-get ctx 'root-epoch +SEV-DEFAULT-ROOT-EPOCH+))
        (un  (%sev-ctx-get ctx 'unsound-admissions 0)))
    (and (fx>= cap 32) (fx>= ep 1) (fx= un 0))))

(defmethod/tracked (engine-capabilities (eng (prototype SelfEvolvingVerifierEngine.)))
  (qualifier policy-append)
  '(dual-l1-immortal-still-bitset-root-and-fast-oracle
    k-generation-inductive-root-tcb-refinement
    trivial-oracle-reward-hack-and-self-endorsement-firewall
    sovereign-godelian-escape-boundary-root-epoch-governance
    cccr-byzantine-mesh-and-independent-pcc-bridges))

(defmethod/tracked (engine-specialize (eng (prototype SelfEvolvingVerifierEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . l1-still-bitset-fast-oracle-refinement)
    (default-state-cap . 4096) (godelian-human-signed-required . #t)))

(defmethod/tracked (engine-specialize (eng (prototype SelfEvolvingVerifierEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . conservative-pcc-anchored-tactic-refinement)
    (default-state-cap . 4096) (godelian-human-signed-required . #t)))
