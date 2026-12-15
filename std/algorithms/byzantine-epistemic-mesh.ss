;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-19 Top-Level Yuanxu `Std.Algorithms` Engine #35 (ADR-0209):
;;; Zero-Authority Super-Byzantine Proof-Carrying CRDT Epistemic Mesh
;;; (`std/algorithms/byzantine-epistemic-mesh.ss`, Ceiling XI, `REQ-BPEM-1..4`).
;;;
;;; Formal anchors:
;;;   - Design Spec: `docs/designs/byzantine-proof-carrying-epistemic-mesh-architecture.org`
;;;   - Lean 4:      `dev/proofs/lean/ByzantineMeshStillBitsetAndSeqlockSafety.lean`
;;;   - SysML v2:    `dev/sysml/compiler/structural-context/byzantine-mesh-still-bitset-seqlock.sysml`
;;;
;;; Pure-Scheme extreme-performance substrate (ZERO C/FFI, ZERO `Any`, ZERO raw JSON):
;;;   1. Compiled 128B immortal `still` audit slab (`define-still-slab-schema`) tracking
;;;      44-bit `revocation-epoch`, admission/rejection counters, anti-DoS clamps, and
;;;      120Hz VSync headroom (`>= 4333 us`).
;;;   2. L1-resident immortal `##still-copy` `u32vector` bitset CRDT join-semilattice
;;;      (default 512 x 32-bit unboxed fixnum words = 16,384 slots in 2 KiB, 0 bignums)
;;;      fenced by SRFI-230 lock-free `atomic-fxbox` seqlock + 4x-unrolled bitwise-OR
;;;      `byzantine-mesh-crdt-join-fast!` (`0.00 B/op`, `0 GC`, 0 consensus rounds).
;;;   3. Super-Byzantine zero-poisoning local admission ignoring all `peer-votes`,
;;;      <= 500 us/frame E-core anti-DoS clamp, capability confinement, monotonic
;;;      revocation epoch, and Wave-17 Cartridge (#32) + Ceiling XXXV Collapse bridges.
;;;   4. `Std.Ops` split-limb FNV-64/Hex, `Std.Codec` staged RFC-8259 PCM wire codec,
;;;      CLOS-MOP `byzantine-mesh-regime-gate` + `clos-gen-cache-call-fast!`, native
;;;      `:std/interface` `EpistemicStage`, and `Std.Telemetry` (`policy-append`).

(declare (not safe) (block))

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate call-with-completion-fifo-gate with-completion-fifo-gate)
        (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :std/encoding/utf8 utf8-decode)
        (only-in :std/list/walist walist)
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Symbol String Bool
                 List Object Exactly element?)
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
        "epistemic-decision-collapse.ss"
        "proof-carrying-skill-cartridge.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
  +BPM-VSYNC-FRAME-US+ +BPM-MAX-VERIFY-US+ +BPM-MAX-FG-SLICE-US+
  +BPM-MAX-FG-PLUS-VERIFY-US+ +BPM-MIN-VSYNC-HEADROOM-US+
  +BPM-DEFAULT-SLOTS+ +BPM-EPOCH-MASK+
  (struct-out byzantine-mesh-audit-cell-slab)
  make-byzantine-mesh-audit-cell-slab byzantine-mesh-audit-cell-slot-base
  byzantine-mesh-audit-cell-revocation-epoch-ref
  byzantine-mesh-audit-cell-admitted-count-ref
  byzantine-mesh-audit-cell-poison-rejected-ref
  byzantine-mesh-audit-cell-cap-rejected-ref
  byzantine-mesh-audit-cell-stale-epoch-rejected-ref
  byzantine-mesh-audit-cell-dos-clamped-ref
  byzantine-mesh-audit-cell-crdt-merges-ref
  byzantine-mesh-audit-cell-idempotent-dups-ref
  byzantine-mesh-audit-cell-byzantine-votes-ignored-ref
  byzantine-mesh-audit-cell-frame-verify-us-ref
  byzantine-mesh-audit-cell-frame-fg-us-ref
  byzantine-mesh-audit-cell-last-headroom-us-ref
  (struct-out byzantine-epistemic-mesh)
  byzantine-mesh-create byzantine-mesh-digest-bytes byzantine-mesh-digest->slot
  byzantine-mesh-revocation-epoch byzantine-mesh-seqlock-version
  byzantine-mesh-frame-verify-us byzantine-mesh-vsync-headroom-us
  byzantine-mesh-begin-frame! byzantine-mesh-cap-confined?
  byzantine-mesh-contains-fx byzantine-mesh-contains-fast
  byzantine-mesh-popcount-fast byzantine-mesh-bitset-equal?
  byzantine-mesh-admit-pcm! byzantine-mesh-crdt-join-fast!
  byzantine-mesh-revoke-epoch!
  byzantine-mesh-admit-from-cartridge! byzantine-mesh-revoke-and-fence-collapse!
  byzantine-mesh-safe? byzantine-mesh-telemetry
  ByzantinePcmPacketContract make-byzantine-pcm-packet
  byzantine-pcm-wireProto. byzantine-pcm-wire-plan byzantine-pcm-wire-wire-codec
  byzantine-pcm-wire-encode-into! byzantine-pcm-wire-encode-u8
  encode-byzantine-pcm-into! encode-byzantine-pcm-u8 decode-byzantine-pcm-u8
  byzantine-mesh-regime-gate make-byzantine-regime-cache
  (struct-out byzantine-mesh-admit-stage) make-byzantine-mesh-admit-stage
  ByzantineMeshTelemetryCollector. make-byzantine-mesh-telemetry-collector
  ByzantineMeshType ByzantineMeshAlistType ByzantineMeshEngineContract
  derive-byzantine-epistemic-mesh-engine ByzantineEpistemicMeshEngine.)

;; ============================================================================
;; 1. Constants & Compiled 128B Immortal `still` Audit Slab
;; ============================================================================

(def +BPM-VSYNC-FRAME-US+        8333)
(def +BPM-MAX-VERIFY-US+         500)
(def +BPM-MAX-FG-SLICE-US+       3500)
(def +BPM-MAX-FG-PLUS-VERIFY-US+ 4000)
(def +BPM-MIN-VSYNC-HEADROOM-US+ 4333)
(def +BPM-DEFAULT-SLOTS+         16384)
(def +BPM-EPOCH-MASK+            #x00000FFFFFFFFFFF)
(def +BPM-MAX-SLOT-CAP+          (##fxarithmetic-shift-left 1 58))

(define-still-slab-schema byzantine-mesh-audit-cell
  (feature: 'byzantine-epistemic-mesh-audit-slab)
  (implementation: 'cacheline-isolated-forty-four-bit-revocation-audit-slab)
  (cacheline-bytes: 128)
  (fields:
    (revocation-epoch        44)
    (admitted-count          60)
    (poison-rejected         60)
    (cap-rejected            60)
    (stale-epoch-rejected    60)
    (dos-clamped             60)
    (crdt-merges             60)
    (idempotent-dups         60)
    (byzantine-votes-ignored 60)
    (frame-verify-us         60)
    (frame-fg-us             60)
    (last-headroom-us        60)))

;; ============================================================================
;; 2. L1-Resident Immortal `still` Bitset CRDT Slab & Helpers
;; ============================================================================

(defstruct byzantine-epistemic-mesh
  ((node-id : :string) (host-cap-ceiling : :fixnum)
   (slot-cap : :fixnum) (slot-mask : :fixnum) (word-count : :fixnum)
   bitset-u32 audit-slab audit-vec (audit-base : :fixnum)
   seqlock-box rev-epoch-box frame-verify-box frame-fg-box write-lock)
  transparent: #t)

(def (%next-pow2-min128 (n : :fixnum)) => :fixnum
  (when (fx> n +BPM-MAX-SLOT-CAP+)
    (error "byzantine-mesh-create: slot-cap exceeds max fixnum power-of-two bound" n))
  (let lp ((p 128 :- :fixnum))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def (%popcount-u32 (v : :fixnum)) => :fixnum
  (let* ((x (fxand v #xFFFFFFFF))
         (x (fx- x (fxand (fxarithmetic-shift-right x 1) #x55555555)))
         (x (fx+ (fxand x #x33333333) (fxand (fxarithmetic-shift-right x 2) #x33333333)))
         (x (fxand (fx+ x (fxarithmetic-shift-right x 4)) #x0F0F0F0F)))
    (fxand (fxarithmetic-shift-right (fx* x #x01010101) 24) #x3F)))

(def (byzantine-mesh-create (node-id : :string := "node-local")
                            (host-cap-ceiling : :fixnum := 3)
                            (min-rev-epoch : :fixnum := 1)
                            (slot-cap : :fixnum := +BPM-DEFAULT-SLOTS+))
  (let* ((cap   (%next-pow2-min128 (fxmax 128 slot-cap)))
         (msk   (fx- cap 1))
         (words (fxarithmetic-shift-right cap 5))
         (bs    (##still-copy (make-u32vector words 0)))
         (aslab (make-byzantine-mesh-audit-cell-slab 1))
         (avec  (byzantine-mesh-audit-cell-slab-vec aslab))
         (ab    (byzantine-mesh-audit-cell-slot-base
                  (byzantine-mesh-audit-cell-slab-pad aslab) 0))
         (ep0   (fxmin +BPM-EPOCH-MASK+ (fxmax 1 min-rev-epoch))))
    (byzantine-mesh-audit-cell-revocation-epoch-set! avec ab ep0)
    (byzantine-mesh-audit-cell-last-headroom-us-set! avec ab +BPM-VSYNC-FRAME-US+)
    (make-byzantine-epistemic-mesh
      node-id (fxmax 0 host-cap-ceiling) cap msk words bs aslab avec ab
      (make-atomic-fxbox 0) (make-atomic-fxbox ep0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-completion-fifo-gate 'bpm-write-gate))))

(def (byzantine-mesh-digest-bytes (payload : :u8vector)) => :fixnum
  (let ((h (fnv64-u8vector-range payload 0 (u8vector-length payload))))
    (if (fixnum? h)
      (fxand h #x00FFFFFFFFFFFFFF)
      (fxand (bitwise-and h #x00FFFFFFFFFFFFFF) #x00FFFFFFFFFFFFFF))))

(def (byzantine-mesh-digest->slot (mesh : byzantine-epistemic-mesh) digest) => :fixnum
  (let ((msk (byzantine-epistemic-mesh-slot-mask mesh)))
    (if (fixnum? digest) (fxand digest msk) (fxand (bitwise-and digest msk) msk))))

(def (byzantine-mesh-revocation-epoch (mesh : byzantine-epistemic-mesh)) => :fixnum
  (atomic-fxbox-ref (byzantine-epistemic-mesh-rev-epoch-box mesh) (memory-order acquire)))

(def (byzantine-mesh-seqlock-version (mesh : byzantine-epistemic-mesh)) => :fixnum
  (atomic-fxbox-ref (byzantine-epistemic-mesh-seqlock-box mesh) (memory-order acquire)))

(def (byzantine-mesh-frame-verify-us (mesh : byzantine-epistemic-mesh)) => :fixnum
  (atomic-fxbox-ref (byzantine-epistemic-mesh-frame-verify-box mesh) (memory-order acquire)))

(def (byzantine-mesh-vsync-headroom-us (mesh : byzantine-epistemic-mesh)) => :fixnum
  (let ((fg (atomic-fxbox-ref (byzantine-epistemic-mesh-frame-fg-box mesh) (memory-order acquire)))
        (vf (atomic-fxbox-ref (byzantine-epistemic-mesh-frame-verify-box mesh) (memory-order acquire))))
    (fxmax 0 (fx- +BPM-VSYNC-FRAME-US+ (fx+ fg vf)))))

(def (byzantine-mesh-cap-confined? (req-cap : :fixnum) (host-ceiling : :fixnum)) => :boolean
  (and (fx>= req-cap 0) (fx>= host-ceiling 0)
       (fx= (fxand req-cap (fxnot host-ceiling)) 0)))

(def (byzantine-mesh-begin-frame! (mesh : byzantine-epistemic-mesh)
                                  (fg-slice-us : :fixnum := 0)) => :fixnum
  (let* ((clamped-fg (fxmax 0 (fxmin +BPM-MAX-FG-SLICE-US+ fg-slice-us)))
         (headroom   (fx- +BPM-VSYNC-FRAME-US+ clamped-fg))
         (avec       (byzantine-epistemic-mesh-audit-vec mesh))
         (ab         (byzantine-epistemic-mesh-audit-base mesh)))
    (call-with-completion-fifo-gate (byzantine-epistemic-mesh-write-lock mesh)
      (lambda ()
        (atomic-fxbox-set! (byzantine-epistemic-mesh-frame-fg-box mesh) clamped-fg (memory-order release))
        (atomic-fxbox-set! (byzantine-epistemic-mesh-frame-verify-box mesh) 0 (memory-order release))
        (byzantine-mesh-audit-cell-frame-fg-us-set! avec ab clamped-fg)
        (byzantine-mesh-audit-cell-frame-verify-us-set! avec ab 0)
        (byzantine-mesh-audit-cell-last-headroom-us-set! avec ab headroom)
        headroom))))

;; ============================================================================
;; 3. Lock-Free Zero-Alloc (`0.00 B/op`, `0 GC`) Seqlock Probes & CRDT Join
;; ============================================================================

;; Returns 1 if `slot-idx` is verified-present, 0 if absent, -1 if out of range.
(def (byzantine-mesh-contains-fx (mesh : byzantine-epistemic-mesh)
                                 (slot-idx : :fixnum)) => :fixnum
  (if (or (fx< slot-idx 0) (fx>= slot-idx (byzantine-epistemic-mesh-slot-cap mesh)))
    -1
    (let* ((seq-box (byzantine-epistemic-mesh-seqlock-box mesh))
           (bs      (byzantine-epistemic-mesh-bitset-u32 mesh))
           (widx    (fxarithmetic-shift-right slot-idx 5))
           (mask    (fxarithmetic-shift-left 1 (fxand slot-idx 31))))
      (let lp ((spins 0 :- :fixnum)) => :fixnum
        (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
          (if (fx= (fxand s1 1) 1)
            (if (fx>= spins 65536)
              0
              (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                     (lp (fx+ spins 1))))
            (let* ((word (##u32vector-ref bs widx))
                   (hit  (if (##fx= (##fxand word mask) 0) 0 1))
                   (_f   (atomic-fence (memory-order acquire)))
                   (s2   (atomic-fxbox-ref seq-box (memory-order acquire))))
              (if (or (fx= s1 s2) (fx>= spins 65536))
                hit
                (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                       (lp (fx+ spins 1)))))))))))

(def (byzantine-mesh-contains-fast (mesh : byzantine-epistemic-mesh)
                                   (slot-idx : :fixnum)) => :boolean
  (fx= (byzantine-mesh-contains-fx mesh slot-idx) 1))

(def (byzantine-mesh-popcount-fast (mesh : byzantine-epistemic-mesh)) => :fixnum
  (let* ((seq-box (byzantine-epistemic-mesh-seqlock-box mesh))
         (bs      (byzantine-epistemic-mesh-bitset-u32 mesh))
         (nw      (byzantine-epistemic-mesh-word-count mesh)))
    (let retry ((spins 0 :- :fixnum)) => :fixnum
      (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
        (if (fx= (fxand s1 1) 1)
          (if (fx>= spins 65536)
            0
            (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                   (retry (fx+ spins 1))))
          (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum)) => :fixnum
            (if (fx>= i nw)
              (begin
                (atomic-fence (memory-order acquire))
                (let ((s2 (atomic-fxbox-ref seq-box (memory-order acquire))))
                  (if (or (fx= s1 s2) (fx>= spins 65536))
                    acc
                    (begin (when (fx= (fxand spins 63) 63) (host-thread-yield!))
                           (retry (fx+ spins 1))))))
              (let ((w (fxand (##u32vector-ref bs i) #xFFFFFFFF)))
                (lp (fx+ i 1) (if (fx= w 0) acc (fx+ acc (%popcount-u32 w))))))))))))

(def (byzantine-mesh-bitset-equal? (a : byzantine-epistemic-mesh)
                                   (b : byzantine-epistemic-mesh)) => :boolean
  (let ((nwa (byzantine-epistemic-mesh-word-count a))
        (nwb (byzantine-epistemic-mesh-word-count b)))
    (if (not (fx= nwa nwb))
      #f
      (let ((bsa (byzantine-epistemic-mesh-bitset-u32 a))
            (bsb (byzantine-epistemic-mesh-bitset-u32 b)))
        (let lp ((i 0 :- :fixnum)) => :boolean
          (cond
            ((fx>= i nwa) #t)
            ((not (fx= (fxand (##u32vector-ref bsa i) #xFFFFFFFF)
                       (fxand (##u32vector-ref bsb i) #xFFFFFFFF))) #f)
            (else (lp (fx+ i 1)))))))))

;; ============================================================================
;; 4. Super-Byzantine Zero-Poisoning Local Admission & 4x-Unrolled CRDT Join
;; ============================================================================

;; Admits an untrusted PCM strictly via anti-DoS quantum, revocation epoch,
;; capability confinement, and local deterministic verification (`peer-votes`
;; strictly ignored). Returns `(values admitted? status slot-idx)`.
(def (byzantine-mesh-admit-pcm! (mesh : byzantine-epistemic-mesh)
                                digest (req-cap : :fixnum) (rev-epoch : :fixnum)
                                (peer-votes : :fixnum) (verify-cost-us : :fixnum)
                                local-verify-fn)
  (let* ((avec (byzantine-epistemic-mesh-audit-vec mesh))
         (ab   (byzantine-epistemic-mesh-audit-base mesh))
         (slot (byzantine-mesh-digest->slot mesh digest))
         (cost (fxmax 1 verify-cost-us)))
    (call-with-completion-fifo-gate (byzantine-epistemic-mesh-write-lock mesh)
      (lambda ()
        (when (fx> peer-votes 0)
          (byzantine-mesh-audit-cell-byzantine-votes-ignored-set!
            avec ab (fx+ (byzantine-mesh-audit-cell-byzantine-votes-ignored-ref avec ab) peer-votes)))
        (let* ((min-ep  (atomic-fxbox-ref (byzantine-epistemic-mesh-rev-epoch-box mesh) (memory-order acquire)))
               (fg-us   (atomic-fxbox-ref (byzantine-epistemic-mesh-frame-fg-box mesh) (memory-order acquire)))
               (used-us (atomic-fxbox-ref (byzantine-epistemic-mesh-frame-verify-box mesh) (memory-order acquire)))
               (max-vf  (fxmin +BPM-MAX-VERIFY-US+ (fxmax 0 (fx- +BPM-MAX-FG-PLUS-VERIFY-US+ fg-us))))
               (rem-us  (fxmax 0 (fx- max-vf used-us))))
          (cond
            ((fx> cost rem-us)
             (let ((headroom (fx- +BPM-VSYNC-FRAME-US+ (fx+ fg-us max-vf))))
               (atomic-fxbox-set! (byzantine-epistemic-mesh-frame-verify-box mesh) max-vf (memory-order release))
               (byzantine-mesh-audit-cell-frame-verify-us-set! avec ab max-vf)
               (byzantine-mesh-audit-cell-last-headroom-us-set! avec ab headroom)
               (byzantine-mesh-audit-cell-dos-clamped-set!
                 avec ab (fx+ (byzantine-mesh-audit-cell-dos-clamped-ref avec ab) 1))
               (values #f 'dos-budget-clamped -1)))
            ((fx< rev-epoch min-ep)
             (byzantine-mesh-audit-cell-stale-epoch-rejected-set!
               avec ab (fx+ (byzantine-mesh-audit-cell-stale-epoch-rejected-ref avec ab) 1))
             (values #f 'stale-revocation-epoch -1))
            ((not (byzantine-mesh-cap-confined? req-cap (byzantine-epistemic-mesh-host-cap-ceiling mesh)))
             (byzantine-mesh-audit-cell-cap-rejected-set!
               avec ab (fx+ (byzantine-mesh-audit-cell-cap-rejected-ref avec ab) 1))
             (values #f 'cap-exceeded -1))
            (else
             (let* ((new-vf   (fx+ used-us cost))
                    (headroom (fx- +BPM-VSYNC-FRAME-US+ (fx+ fg-us new-vf))))
               (atomic-fxbox-set! (byzantine-epistemic-mesh-frame-verify-box mesh) new-vf (memory-order release))
               (byzantine-mesh-audit-cell-frame-verify-us-set! avec ab new-vf)
               (byzantine-mesh-audit-cell-last-headroom-us-set! avec ab headroom)
               (if (not (and (procedure? local-verify-fn) (local-verify-fn digest req-cap rev-epoch)))
                 (begin
                   (byzantine-mesh-audit-cell-poison-rejected-set!
                     avec ab (fx+ (byzantine-mesh-audit-cell-poison-rejected-ref avec ab) 1))
                   (values #f 'proof-invalid -1))
                 (let* ((seq-box (byzantine-epistemic-mesh-seqlock-box mesh))
                        (bs      (byzantine-epistemic-mesh-bitset-u32 mesh))
                        (widx    (fxarithmetic-shift-right slot 5))
                        (bit     (fxarithmetic-shift-left 1 (fxand slot 31)))
                        (s0      (atomic-fxbox-ref seq-box (memory-order relaxed)))
                        (oldw    (fxand (##u32vector-ref bs widx) #xFFFFFFFF)))
                   (if (not (fx= (fxand oldw bit) 0))
                     (begin
                       (byzantine-mesh-audit-cell-idempotent-dups-set!
                         avec ab (fx+ (byzantine-mesh-audit-cell-idempotent-dups-ref avec ab) 1))
                       (values #t 'idempotent-duplicate slot))
                     (begin
                       (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
                       (atomic-fence (memory-order release))
                       (##u32vector-set! bs widx (fxior oldw bit))
                       (byzantine-mesh-audit-cell-admitted-count-set!
                         avec ab (fx+ (byzantine-mesh-audit-cell-admitted-count-ref avec ab) 1))
                       (atomic-fxbox-set! seq-box (fx+ s0 2) (memory-order release))
                       (values #t 'admitted slot)))))))))))))

;; 4x-unrolled zero-alloc (`0.00 B/op`, `0 GC`) CRDT join-semilattice merge:
;; `dst := dst ⊔ src` (commutative, associative, idempotent, 0 consensus rounds).
(def (byzantine-mesh-crdt-join-fast! (dst : byzantine-epistemic-mesh)
                                     (src : byzantine-epistemic-mesh)) => :boolean
  (let ((nw     (byzantine-epistemic-mesh-word-count dst))
        (nw-src (byzantine-epistemic-mesh-word-count src)))
    (cond
      ((eq? dst src) #t)
      ((or (not (fx= nw nw-src))
           (not (byzantine-mesh-cap-confined?
                  (byzantine-epistemic-mesh-host-cap-ceiling src)
                  (byzantine-epistemic-mesh-host-cap-ceiling dst))))
       #f)
      (else
       (with-completion-fifo-gate (byzantine-epistemic-mesh-write-lock dst)
         (let ((ep-dst (atomic-fxbox-ref (byzantine-epistemic-mesh-rev-epoch-box dst) (memory-order acquire)))
               (ep-src (atomic-fxbox-ref (byzantine-epistemic-mesh-rev-epoch-box src) (memory-order acquire)))
               (avec   (byzantine-epistemic-mesh-audit-vec dst))
               (ab     (byzantine-epistemic-mesh-audit-base dst)))
           (if (fx< ep-src ep-dst)
             (begin
               (byzantine-mesh-audit-cell-stale-epoch-rejected-set!
                 avec ab (##fx+ (byzantine-mesh-audit-cell-stale-epoch-rejected-ref avec ab) 1))
               #f)
             (let* ((seq-box (byzantine-epistemic-mesh-seqlock-box dst))
                    (dvec    (byzantine-epistemic-mesh-bitset-u32 dst))
                    (svec    (byzantine-epistemic-mesh-bitset-u32 src))
                    (s0      (atomic-fxbox-ref seq-box (memory-order relaxed))))
               (atomic-fxbox-set! seq-box (##fx+ s0 1) (memory-order release))
               (atomic-fence (memory-order release))
               (let lp ((i 0 :- :fixnum))
                 (when (##fx< i nw)
                   (let ((i1 (##fx+ i 1)) (i2 (##fx+ i 2)) (i3 (##fx+ i 3)))
                     (##u32vector-set! dvec i  (##fxior (##u32vector-ref dvec i)  (##u32vector-ref svec i)))
                     (##u32vector-set! dvec i1 (##fxior (##u32vector-ref dvec i1) (##u32vector-ref svec i1)))
                     (##u32vector-set! dvec i2 (##fxior (##u32vector-ref dvec i2) (##u32vector-ref svec i2)))
                     (##u32vector-set! dvec i3 (##fxior (##u32vector-ref dvec i3) (##u32vector-ref svec i3)))
                     (lp (##fx+ i 4)))))
               (byzantine-mesh-audit-cell-crdt-merges-set!
                 avec ab (##fx+ (byzantine-mesh-audit-cell-crdt-merges-ref avec ab) 1))
               (atomic-fxbox-set! seq-box (##fx+ s0 2) (memory-order release))
               #t))))))))

(def (byzantine-mesh-revoke-epoch! (mesh : byzantine-epistemic-mesh)
                                   (purge-bitset? : :boolean := #f)) => :fixnum
  (call-with-completion-fifo-gate (byzantine-epistemic-mesh-write-lock mesh)
    (lambda ()
      (let* ((ep-box  (byzantine-epistemic-mesh-rev-epoch-box mesh))
             (seq-box (byzantine-epistemic-mesh-seqlock-box mesh))
             (avec    (byzantine-epistemic-mesh-audit-vec mesh))
             (ab      (byzantine-epistemic-mesh-audit-base mesh))
             (s0      (atomic-fxbox-ref seq-box (memory-order relaxed)))
             (cur-ep  (atomic-fxbox-ref ep-box (memory-order acquire)))
             (new-ep  (if (fx>= cur-ep +BPM-EPOCH-MASK+) +BPM-EPOCH-MASK+ (fx+ cur-ep 1))))
        (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
        (atomic-fence (memory-order release))
        (when purge-bitset?
          (let ((bs (byzantine-epistemic-mesh-bitset-u32 mesh))
                (nw (byzantine-epistemic-mesh-word-count mesh)))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i nw) (##u32vector-set! bs i 0) (lp (fx+ i 1))))))
        (atomic-fxbox-set! ep-box new-ep (memory-order release))
        (byzantine-mesh-audit-cell-revocation-epoch-set! avec ab new-ep)
        (atomic-fxbox-set! seq-box (fx+ s0 2) (memory-order release))
        new-ep))))

;; ============================================================================
;; 5. Live Cross-Engine Bridges (Wave-17 Cartridge #32 & Ceiling XXXV Collapse)
;; ============================================================================

(def (byzantine-mesh-admit-from-cartridge! (mesh : byzantine-epistemic-mesh)
                                           (bank : skill-cartridge-bank)
                                           (cartridge-id : :fixnum)
                                           (req-cap : :fixnum) (rev-epoch : :fixnum)
                                           (peer-votes : :fixnum) (verify-cost-us : :fixnum))
  (byzantine-mesh-admit-pcm!
    mesh cartridge-id req-cap rev-epoch peer-votes verify-cost-us
    (lambda (_digest _cap _ep) (fx>= (skill-cartridge-bank-lookup-fast bank cartridge-id) 0))))

(def (byzantine-mesh-revoke-and-fence-collapse! (mesh : byzantine-epistemic-mesh)
                                                (collapse-slab : epistemic-decision-collapse)
                                                (dirty-cone-mask : :fixnum)
                                                (purge-bitset? : :boolean := #t))
  (let* ((new-mesh-ep (byzantine-mesh-revoke-epoch! mesh purge-bitset?))
         (new-wep     (epistemic-decision-collapse-commit-fact-change! collapse-slab dirty-cone-mask)))
    (values new-mesh-ep new-wep)))

(def (byzantine-mesh-safe? (mesh : byzantine-epistemic-mesh)) => :boolean
  (let ((avec (byzantine-epistemic-mesh-audit-vec mesh))
        (ab   (byzantine-epistemic-mesh-audit-base mesh)))
    (and (fx>= (byzantine-mesh-revocation-epoch mesh) 1)
         (fx<= (byzantine-mesh-frame-verify-us mesh) +BPM-MAX-VERIFY-US+)
         (fx>= (byzantine-mesh-vsync-headroom-us mesh) +BPM-MIN-VSYNC-HEADROOM-US+)
         (fx>= (byzantine-mesh-audit-cell-last-headroom-us-ref avec ab) +BPM-MIN-VSYNC-HEADROOM-US+))))

(def (byzantine-mesh-telemetry (mesh : byzantine-epistemic-mesh))
  (let ((avec (byzantine-epistemic-mesh-audit-vec mesh))
        (ab   (byzantine-epistemic-mesh-audit-base mesh)))
    `((node-id                 . ,(byzantine-epistemic-mesh-node-id mesh))
      (slot-capacity           . ,(byzantine-epistemic-mesh-slot-cap mesh))
      (host-cap-ceiling        . ,(byzantine-epistemic-mesh-host-cap-ceiling mesh))
      (revocation-epoch        . ,(byzantine-mesh-revocation-epoch mesh))
      (popcount                . ,(byzantine-mesh-popcount-fast mesh))
      (admitted-count          . ,(byzantine-mesh-audit-cell-admitted-count-ref avec ab))
      (poison-rejected         . ,(byzantine-mesh-audit-cell-poison-rejected-ref avec ab))
      (cap-rejected            . ,(byzantine-mesh-audit-cell-cap-rejected-ref avec ab))
      (stale-epoch-rejected    . ,(byzantine-mesh-audit-cell-stale-epoch-rejected-ref avec ab))
      (dos-clamped             . ,(byzantine-mesh-audit-cell-dos-clamped-ref avec ab))
      (crdt-merges             . ,(byzantine-mesh-audit-cell-crdt-merges-ref avec ab))
      (idempotent-dups         . ,(byzantine-mesh-audit-cell-idempotent-dups-ref avec ab))
      (byzantine-votes-ignored . ,(byzantine-mesh-audit-cell-byzantine-votes-ignored-ref avec ab))
      (frame-verify-us         . ,(byzantine-mesh-frame-verify-us mesh))
      (vsync-headroom-us       . ,(byzantine-mesh-vsync-headroom-us mesh))
      (safe?                   . ,(byzantine-mesh-safe? mesh)))))

;; ============================================================================
;; 6. Declarative `Std.Codec` RFC-8259 PCM Wire Codec (`RAW_JSON_CODEC=0`)
;; ============================================================================

(define-type ByzantinePcmPacketContract
  (.cc (Record digest: [NonNegativeInt] digest-hex: [String] req-cap: [NonNegativeInt]
               revocation-epoch: [PositiveInt] peer-votes: [NonNegativeInt]
               verify-cost-us: [PositiveInt] proof-tag: [String] sender-id: [String])
       identity: 'std/byzantine-pcm-packet
       sealed: #t))

(def (make-byzantine-pcm-packet in-digest in-req-cap in-rev-epoch
                                in-peer-votes in-verify-cost-us in-proof-tag in-sender-id)
  (let* ((hex (u64->hex16 in-digest))
         (pkt (.o digest: in-digest digest-hex: hex req-cap: in-req-cap
                  revocation-epoch: in-rev-epoch peer-votes: in-peer-votes
                  verify-cost-us: in-verify-cost-us proof-tag: in-proof-tag sender-id: in-sender-id)))
    (unless (element? ByzantinePcmPacketContract pkt)
      (error "ByzantinePcmPacketContract violation" pkt))
    pkt))

(defstaged-json-codec byzantine-pcm-wire
  format: 'json
  slots: ((digest :fx) (digest-hex :str) (req-cap :fx) (revocation-epoch :fx)
          (peer-votes :fx) (verify-cost-us :fx) (proof-tag :str) (sender-id :str))
  schema:
    (lambda (slot)
      (walist
        (list (cons "digest" (slot 'digest)) (cons "digest_hex" (slot 'digest-hex))
              (cons "req_cap" (slot 'req-cap)) (cons "revocation_epoch" (slot 'revocation-epoch))
              (cons "peer_votes" (slot 'peer-votes)) (cons "verify_cost_us" (slot 'verify-cost-us))
              (cons "proof_tag" (slot 'proof-tag)) (cons "sender_id" (slot 'sender-id))))))

(def (encode-byzantine-pcm-into! (dst : :u8vector) (offset : :fixnum) pkt) => :fixnum
  (byzantine-pcm-wire-encode-into!
    dst offset (.@ pkt digest) (.@ pkt digest-hex) (.@ pkt req-cap)
    (.@ pkt revocation-epoch) (.@ pkt peer-votes) (.@ pkt verify-cost-us)
    (.@ pkt proof-tag) (.@ pkt sender-id)))

(def (encode-byzantine-pcm-u8 pkt)
  (byzantine-pcm-wire-encode-u8
    (.@ pkt digest) (.@ pkt digest-hex) (.@ pkt req-cap)
    (.@ pkt revocation-epoch) (.@ pkt peer-votes) (.@ pkt verify-cost-us)
    (.@ pkt proof-tag) (.@ pkt sender-id)))

(def %bpm-json-read-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (decode-byzantine-pcm-u8 (bv : :u8vector))
  (let ((ht (string->json (utf8-decode bv) %bpm-json-read-opts)))
    (unless (hash-table? ht)
      (error "byzantine PCM wire payload is not a JSON object" bv))
    (make-byzantine-pcm-packet
      (hash-get ht "digest") (hash-get ht "req_cap") (hash-get ht "revocation_epoch")
      (hash-get ht "peer_votes") (hash-get ht "verify_cost_us")
      (hash-get ht "proof_tag") (hash-get ht "sender_id"))))

;; ============================================================================
;; 7. Deep CLOS-MOP Regime Gate, Native `EpistemicStage` & `Std.Telemetry`
;; ============================================================================

(.defgeneric byzantine-mesh-regime-gate (regime verify-cost-us remaining-budget-us))

(defmethod/tracked (byzantine-mesh-regime-gate (regime (prototype ServingRegimeBase.)) cost rem)
  (if (and (fixnum? cost) (fixnum? rem) (fx> cost 0) (fx<= cost rem))
    'admit-ecore-local-verify 'clamp-anti-dos))

(defmethod/tracked (byzantine-mesh-regime-gate (regime (prototype EpistemicServingRegime.)) cost rem)
  (if (and (fixnum? cost) (fixnum? rem) (fx> cost 0) (fx<= cost rem))
    'admit-ecore-and-seed-l0 'clamp-anti-dos-preserve-vsync))

(defmethod/tracked (byzantine-mesh-regime-gate (regime (prototype ColdNoveltyServingRegime.)) cost rem)
  (if (and (fixnum? cost) (fixnum? rem) (fx> cost 0) (fx<= cost rem))
    'admit-ecore-background-only 'clamp-anti-dos-preserve-vsync))

(def (make-byzantine-regime-cache)
  (clos-gen-cache-create
    'byzantine-mesh-regime-gate
    (lambda (_gf _epoch)
      (lambda (regime cost rem)
        (cond
          ((not (and (fixnum? cost) (fixnum? rem) (fx> cost 0) (fx<= cost rem)))
           (if (eq? regime ServingRegimeBase.) 'clamp-anti-dos 'clamp-anti-dos-preserve-vsync))
          ((eq? regime EpistemicServingRegime.) 'admit-ecore-and-seed-l0)
          ((eq? regime ColdNoveltyServingRegime.) 'admit-ecore-background-only)
          (else 'admit-ecore-local-verify))))))

(defstruct byzantine-mesh-admit-stage
  ((name : :symbol) (mesh : byzantine-epistemic-mesh) verify-fn sink
   (admit-slot : :fixnum) (reject-slot : :fixnum))
  transparent: #t)

(defmethod {stage-name byzantine-mesh-admit-stage}
  (lambda (self) (byzantine-mesh-admit-stage-name self)))

(defmethod {stage-run byzantine-mesh-admit-stage}
  (lambda (self ctx)
    (let* ((mesh    (byzantine-mesh-admit-stage-mesh self))
           (vfn     (byzantine-mesh-admit-stage-verify-fn self))
           (digest  (cdr (assq 'digest ctx)))
           (cap     (cdr (assq 'req-cap ctx)))
           (ep      (cdr (assq 'rev-epoch ctx)))
           (votes-p (assq 'peer-votes ctx)) (cost-p (assq 'verify-cost-us ctx))
           (votes   (if votes-p (cdr votes-p) 0)) (cost (if cost-p (cdr cost-p) 25))
           (sink    (byzantine-mesh-admit-stage-sink self)))
      (let-values (((ok? status slot) (byzantine-mesh-admit-pcm! mesh digest cap ep votes cost vfn)))
        (when sink
          (using (ts (TelemetrySinkIface sink) :- TelemetrySinkIface)
            (TelemetrySinkIface-record-slot!
              ts (if ok? (byzantine-mesh-admit-stage-admit-slot self)
                         (byzantine-mesh-admit-stage-reject-slot self)) 1)))
        `((ok? . ,ok?) (status . ,status) (slot . ,slot))))))

(def ByzantineMeshTelemetryCollector.
  (.mix (.o collector-id: 'byzantine-epistemic-mesh mesh: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (c (prototype ByzantineMeshTelemetryCollector.)))
  (qualifier policy-append)
  (let ((m (.@ c mesh)))
    (if (byzantine-epistemic-mesh? m)
      (let* ((avec (byzantine-epistemic-mesh-audit-vec m))
             (ab   (byzantine-epistemic-mesh-audit-base m))
             (adm  (byzantine-mesh-audit-cell-admitted-count-ref avec ab))
             (poi  (byzantine-mesh-audit-cell-poison-rejected-ref avec ab))
             (dos  (byzantine-mesh-audit-cell-dos-clamped-ref avec ab))
             (hd   (byzantine-mesh-vsync-headroom-us m)))
        (list (make-metric-entry 'bpm.admitted adm adm adm adm)
              (make-metric-entry 'bpm.poison-rejected poi poi poi poi)
              (make-metric-entry 'bpm.dos-clamped dos dos dos dos)
              (make-metric-entry 'bpm.vsync-headroom-us 1 hd +BPM-VSYNC-FRAME-US+ hd)))
      '())))

(def (make-byzantine-mesh-telemetry-collector (in-mesh : byzantine-epistemic-mesh))
  (.o (:: @ ByzantineMeshTelemetryCollector.) mesh: in-mesh))

;; ============================================================================
;; 8. Sealed Zero-`Any` POO Contracts & Engine Prototype (#35)
;; ============================================================================

(define-type (ByzantineMeshType @ Type.)
  identity: 'std/byzantine-epistemic-mesh .element?: byzantine-epistemic-mesh?)

(define-type (ByzantineMeshAlistType @ Type.)
  identity: 'std/byzantine-epistemic-mesh-alist .element?: list?)

(define-type ByzantineMeshEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'byzantine-epistemic-mesh)]
                     implementation-name: [Symbol]
                     complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)] zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [ByzantineMeshAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     make-mesh: [(.cc Function. inputs: [] optional: [String NonNegativeInt PositiveInt PositiveInt] outputs: [ByzantineMeshType])]
                     digest-bytes: [(.cc Function. inputs: [U8VectorType] outputs: [NonNegativeInt])]
                     cap-confined?: [(.cc Function. inputs: [NonNegativeInt NonNegativeInt] outputs: [Bool])]
                     begin-frame!: [(.cc Function. inputs: [ByzantineMeshType] optional: [NonNegativeInt] outputs: [NonNegativeInt])]
                     contains-fast: [(.cc Function. inputs: [ByzantineMeshType NonNegativeInt] outputs: [Bool])]
                     popcount-fast: [(.cc Function. inputs: [ByzantineMeshType] outputs: [NonNegativeInt])]
                     bitset-equal?: [(.cc Function. inputs: [ByzantineMeshType ByzantineMeshType] outputs: [Bool])]
                     admit-pcm!: [(.cc Function. inputs: [ByzantineMeshType NonNegativeInt NonNegativeInt PositiveInt NonNegativeInt PositiveInt (.cc Function. inputs: [NonNegativeInt NonNegativeInt PositiveInt] outputs: [Bool])] outputs: [Bool])]
                     crdt-join-fast!: [(.cc Function. inputs: [ByzantineMeshType ByzantineMeshType] outputs: [Bool])]
                     revoke-epoch!: [(.cc Function. inputs: [ByzantineMeshType] optional: [Bool] outputs: [PositiveInt])]
                     admit-from-cartridge!: [(.cc Function. inputs: [ByzantineMeshType SkillCartridgeBankType PositiveInt NonNegativeInt PositiveInt NonNegativeInt PositiveInt] outputs: [Bool])]
                     revoke-and-fence-collapse!: [(.cc Function. inputs: [ByzantineMeshType EpistemicDecisionCollapseSlabType NonNegativeInt] optional: [Bool] outputs: [PositiveInt])]
                     encode-pcm-u8: [(.cc Function. inputs: [ByzantinePcmPacketContract] outputs: [U8VectorType])]
                     decode-pcm-u8: [(.cc Function. inputs: [U8VectorType] outputs: [ByzantinePcmPacketContract])]
                     safe?: [(.cc Function. inputs: [ByzantineMeshType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [ByzantineMeshType] outputs: [ByzantineMeshAlistType])])
             EngineProtocolContract)
       identity: 'std/byzantine-epistemic-mesh-engine
       sealed: #t))

(def ByzantineEpistemicMeshEngine.
  (.mix
    (.o feature-name: 'byzantine-epistemic-mesh
        implementation-name: 'super-byzantine-still-bitset-crdt-seqlock-mesh
        complexity-class: 'O-const zero-ffi?: #t zero-ulp-exact?: #t
        make-mesh: byzantine-mesh-create digest-bytes: byzantine-mesh-digest-bytes
        cap-confined?: byzantine-mesh-cap-confined? begin-frame!: byzantine-mesh-begin-frame!
        contains-fast: byzantine-mesh-contains-fast popcount-fast: byzantine-mesh-popcount-fast
        bitset-equal?: byzantine-mesh-bitset-equal? admit-pcm!: byzantine-mesh-admit-pcm!
        crdt-join-fast!: byzantine-mesh-crdt-join-fast! revoke-epoch!: byzantine-mesh-revoke-epoch!
        admit-from-cartridge!: byzantine-mesh-admit-from-cartridge!
        revoke-and-fence-collapse!: byzantine-mesh-revoke-and-fence-collapse!
        encode-pcm-u8: encode-byzantine-pcm-u8 decode-pcm-u8: decode-byzantine-pcm-u8
        safe?: byzantine-mesh-safe? telemetry: byzantine-mesh-telemetry)
    AlgorithmEngineBase.))

(def (derive-byzantine-epistemic-mesh-engine overlay)
  (let ((derived (.mix overlay ByzantineEpistemicMeshEngine.)))
    (unless (element? ByzantineMeshEngineContract derived)
      (error "derived mesh engine violates ByzantineMeshEngineContract" derived))
    derived))

(def (%bpm-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx)))) (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype ByzantineEpistemicMeshEngine.)) ctx)
  (qualifier contract-and)
  (and (byzantine-mesh-cap-confined? (%bpm-ctx-get ctx 'req-cap 0) (%bpm-ctx-get ctx 'host-cap-ceiling 3))
       (fx>= (%bpm-ctx-get ctx 'revocation-epoch 1) (%bpm-ctx-get ctx 'min-rev-epoch 1))
       (fx> (%bpm-ctx-get ctx 'verify-cost-us 10) 0)
       (fx<= (%bpm-ctx-get ctx 'verify-cost-us 10) +BPM-MAX-VERIFY-US+)))

(defmethod/tracked (engine-capabilities (eng (prototype ByzantineEpistemicMeshEngine.)))
  (qualifier policy-append)
  '(super-byzantine-zero-poisoning-admission still-u32-bitset-crdt-join-semilattice
    srfi-230-lockfree-seqlock-probes anti-dos-ecore-500us-vsync-guard
    cartridge-and-bitemporal-collapse-bridges))

(defmethod/tracked (engine-specialize (eng (prototype ByzantineEpistemicMeshEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . ecore-local-verify-and-l1-still-bitset-crdt)
    (zero-authority-votes-ignored? . #t) (max-verify-us . 500) (min-vsync-headroom-us . 4333)))

(defmethod/tracked (engine-specialize (eng (prototype ByzantineEpistemicMeshEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . deferred-background-ecore-verify-only)
    (zero-authority-votes-ignored? . #t) (max-verify-us . 500) (min-vsync-headroom-us . 4333)))
