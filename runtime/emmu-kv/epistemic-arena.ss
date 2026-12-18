;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0179: Native Scheme Dual-Plane EMMU Arena, 128-bit Ghost-Resonance Scan,
;;; Anti-Trap Firewall, SRFI-226 Virtual Capabilities, Routing Sketch &
;;; Closed-Loop Escape-Velocity Orchestrator (`runtime/emmu-kv/epistemic-arena.ss`).
;;; Synchronized with:
;;;   - `docs/40-49-specs/41.01-emmu-core-ontology-cartridge-and-packstore.org`
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u64-le)
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/runtime/emmu-kv/spec-memo-index
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-dram-restore-admit?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export (struct-out emmu-direct-arena)
        emmu-direct-arena-closed?
        +emmu-direct-phase-free+
        +emmu-direct-phase-plasma+
        +emmu-direct-phase-liquid+
        +emmu-direct-phase-crystalline+
        +emmu-direct-phase-symbolic+
        +emmu-direct-flag-phys-pinned+
        +emmu-direct-flag-dred-alive+
        +emmu-direct-flag-verified+
        emmu-arena-create-direct
        emmu-arena-free-direct!
        emmu-arena-closed-direct?
        emmu-planes-disjoint-direct
        emmu-publish-direct!
        emmu-evict-slot-direct!
        emmu-pcore-read-direct
        emmu-pricing-sweep-direct!
        emmu-dred-invalidate-direct!
        emmu-verify-milestone-direct!
        emmu-symbolic-escape-direct!
        emmu-deterministic-recall-direct!
        emmu-cap-suspend-direct
        emmu-cap-resume-direct
        emmu-firewall-rollback-direct!
        emmu-firewall-quarantined-direct
        emmu-firewall-reset-direct!
        emmu-ghost-scan-direct
        emmu-escape-execute-direct!
        emmu-vm-record-hit-direct!
        emmu-arena-routing-sketch
        EpistemicArenaContract.
        epistemic-arena-sealed?)

(def +emmu-direct-phase-free+        0)
(def +emmu-direct-phase-plasma+      1)
(def +emmu-direct-phase-liquid+      2)
(def +emmu-direct-phase-crystalline+ 3)
(def +emmu-direct-phase-symbolic+    4)

(def +emmu-direct-flag-phys-pinned+ 1)
(def +emmu-direct-flag-dred-alive+  2)
(def +emmu-direct-flag-verified+    4)

(def +emmu-max-capacity+ (arithmetic-shift 1 22))
(def +emmu-ghost-max-hamming+ 128)

;; Structurally disjoint still-pinned Plane-A (lock-free P-core seqlock) and
;; Plane-B (E-core mutable control) typed Gambit numeric vectors.
(defstruct emmu-direct-arena
  (mu
   capacity
   closed-b       ; atomic-fxbox (0=open, 1=closed exact-once fence)
   next-gen
   ;; Firewall state
   consecutive-rollbacks
   quarantined
   ;; Plane A (still-pinned lock-free seqlock arrays)
   seq-ver        ; u32vector [capacity]  (bit0=writing, bit1=dred-invalid)
   seq-boxes      ; vector    [capacity]  of atomic-fxbox mirroring seq-ver
   h-spine        ; still u8vector  [capacity * 32]
   ghost-sig      ; still u8vector  [capacity * 16]
   epoch-gen      ; still u32vector [capacity]
   domain-tag     ; still u32vector [capacity]
   token-len      ; still u32vector [capacity]
   max-rho-q16    ; still u32vector [capacity]
   ;; Plane B (control / pricing / DRed / MoE sketch arrays)
   phys-slab-id   ; u32vector [capacity]
   scope-ckpt-id  ; u32vector [capacity]
   segment-role   ; u8vector  [capacity]
   thermo-phase   ; u8vector  [capacity]
   shadow-price   ; f32vector [capacity]
   verified-us    ; u32vector [capacity]
   flags          ; u32vector [capacity]
   dred-epoch     ; u32vector [capacity]
   dred-inval     ; u64vector [capacity]
   routing-sketch ; u64vector [capacity]
   )
  final: #t)

(defrules %with-arena-lock-fast ()
  ((_ a body ...)
   (with-completion-fifo-gate (emmu-direct-arena-mu a) body ...)))

(def (%u8-slice-eq? (a : :u8vector) (a-off : :fixnum) (b : :u8vector) (b-off : :fixnum) (len : :fixnum))
  (let loop ((i 0))
    (if (fx>= i len)
      #t
      (if (fx= (u8vector-ref a (fx+ a-off i)) (u8vector-ref b (fx+ b-off i)))
        (loop (fx+ i 1))
        #f))))

;; 128-bit Hamming distance using Gambit built-in `bit-count` over 2x64-bit limbs.
(def (%u8-load-u64-le (v : :u8vector) (off : :fixnum)) (u8-ref-u64-le v off))

(def (%hamming128-preloaded (a : :u8vector) (a-off : :fixnum) b0 b1) => :fixnum
  (fx+ (bit-count (bitwise-xor (%u8-load-u64-le a a-off) b0))
       (bit-count (bitwise-xor (%u8-load-u64-le a (fx+ a-off 8)) b1))))

(def (%emmu-u32-exact? x)
  (and (integer? x) (exact? x) (>= x 0) (<= x #xFFFFFFFF)))

(def (%emmu-finite-fl? x)
  (and (flonum? x) (not (flnan? x)) (not (flinfinite? x))))

(def (%shadow-price-f32 (prefill-flops-k : :fixnum) (verified-work-us : :fixnum)
                        (bytes : :fixnum) (decay : :flonum) (gamma : :flonum)) => :flonum
  (let* ((denom (if (fx> bytes 0) (exact->inexact bytes) 1.0))
         (d     (if (and (%emmu-finite-fl? decay) (fl> decay 0.0)) decay 0.0))
         (g     (if (and (%emmu-finite-fl? gamma) (fl> gamma 0.0)) gamma 0.0))
         (num   (fl+ (exact->inexact (fxmax 0 prefill-flops-k))
                     (fl* g (exact->inexact (fxmax 0 verified-work-us))))))
    (fl* (fl/ num denom) d)))

(def (emmu-arena-create-direct (capacity : :fixnum))
  (if (or (fx<= capacity 0) (fx> capacity +emmu-max-capacity+)
          (not (exec-residency-current-dram-restore-admit?)))
    #f
    (let ((sboxes (make-vector capacity #f)))
      (let lp ((i 0))
        (when (fx< i capacity)
          (vector-set! sboxes i (make-atomic-fxbox 2))
          (lp (fx+ i 1))))
      (make-emmu-direct-arena
       (make-completion-fifo-gate 'emmu-direct-arena)
       capacity
       (make-atomic-fxbox 0)
       1
       0
       0
       (##still-copy (make-u32vector capacity 2))
       sboxes
       (##still-copy (make-u8vector (fx* capacity 32) 0))
       (##still-copy (make-u8vector (fx* capacity 16) 0))
       (##still-copy (make-u32vector capacity 0))
       (##still-copy (make-u32vector capacity 0))
       (##still-copy (make-u32vector capacity 0))
       (##still-copy (make-u32vector capacity 0))
       (make-u32vector capacity 0)
       (make-u32vector capacity 0)
       (make-u8vector capacity 0)
       (make-u8vector capacity +emmu-direct-phase-free+)
       (make-f32vector capacity 0.0)
       (make-u32vector capacity 0)
       (make-u32vector capacity 0)
       (make-u32vector capacity 0)
       (make-u64vector capacity 1)
       (make-u64vector capacity 0)))))

(def (emmu-arena-free-direct! a)
  (when (emmu-direct-arena? a)
    (when (fx= (atomic-fxbox-swap! (emmu-direct-arena-closed-b a) 1 (memory-order acquire-release)) 0)
      (%with-arena-lock-fast a
        (emmu-direct-arena-quarantined-set! a 1))))
  (void))

(def (emmu-arena-closed-direct? a) => :boolean
  (if (not (emmu-direct-arena? a))
    #t
    (fx= (atomic-fxbox-ref (emmu-direct-arena-closed-b a) (memory-order acquire)) 1)))

(def (emmu-direct-arena-closed? a) => :boolean
  (emmu-arena-closed-direct? a))

;; Plane A and Plane B are separate Gambit vector objects (strictly disjoint).
(def (emmu-planes-disjoint-direct a) => :fixnum
  (if (and (emmu-direct-arena? a)
           (not (emmu-arena-closed-direct? a))
           (not (eq? (emmu-direct-arena-seq-ver a) (emmu-direct-arena-flags a))))
    1
    0))

(def (emmu-publish-direct! a (slot : :fixnum) h-spine ghost-sig
                           (domain-tag : :fixnum) (token-len : :fixnum)
                           (max-rho-q16 : :fixnum) (segment-role : :fixnum)
                           (phys-slab-id : :fixnum) (scope-ckpt-id : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-arena-closed-direct? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (not (u8vector? h-spine))
          (fx< (u8vector-length h-spine) 32)
          (fx<= domain-tag 0)
          (not (%emmu-u32-exact? domain-tag))
          (fx< token-len 0)
          (fx< max-rho-q16 0)
          (fx< segment-role 0)
          (not (%emmu-u32-exact? phys-slab-id))
          (not (%emmu-u32-exact? scope-ckpt-id)))
    0
    (%with-arena-lock-fast a
      (let ((ng (emmu-direct-arena-next-gen a)))
        (if (or (emmu-arena-closed-direct? a) (>= ng #xFFFFFFFF))
          0
          (let* ((seq-v (emmu-direct-arena-seq-ver a))
                 (sbox  (vector-ref (emmu-direct-arena-seq-boxes a) slot))
                 (seq0  (atomic-fxbox-ref sbox (memory-order relaxed)))
                 (base  (bitwise-and seq0 #xFFFFFFFC)))
            (if (not (= (bitwise-and seq0 1) 0))
              0
              (let ((odd-v  (bitwise-ior base 1))
                    (even-v (bitwise-and (+ base 4) #xFFFFFFFF)))
                (atomic-fxbox-set! sbox odd-v (memory-order release))
                (u32vector-set! seq-v slot odd-v)
                (atomic-fence (memory-order release))
                (emmu-direct-arena-next-gen-set! a (+ ng 1))
                (subu8vector-move! h-spine 0 32 (emmu-direct-arena-h-spine a) (fx* slot 32))
                (let ((gs-dst (emmu-direct-arena-ghost-sig a))
                      (goff   (fx* slot 16)))
                  (if (and (u8vector? ghost-sig) (fx>= (u8vector-length ghost-sig) 16))
                    (subu8vector-move! ghost-sig 0 16 gs-dst goff)
                    (let loop ((i 0))
                      (when (fx< i 16)
                        (u8vector-set! gs-dst (fx+ goff i) 0)
                        (loop (fx+ i 1))))))
                (u32vector-set! (emmu-direct-arena-epoch-gen a) slot ng)
                (u32vector-set! (emmu-direct-arena-domain-tag a) slot domain-tag)
                (u32vector-set! (emmu-direct-arena-token-len a) slot (bitwise-and token-len #xFFFF))
                (u32vector-set! (emmu-direct-arena-max-rho-q16 a) slot (bitwise-and max-rho-q16 #xFFFF))
                (u32vector-set! (emmu-direct-arena-phys-slab-id a) slot phys-slab-id)
                (u32vector-set! (emmu-direct-arena-scope-ckpt-id a) slot scope-ckpt-id)
                (u8vector-set!  (emmu-direct-arena-segment-role a) slot (bitwise-and segment-role #xFF))
                (u8vector-set!  (emmu-direct-arena-thermo-phase a) slot +emmu-direct-phase-liquid+)
                (f32vector-set! (emmu-direct-arena-shadow-price a) slot 1.0)
                (u32vector-set! (emmu-direct-arena-verified-us a) slot 0)
                (u32vector-set! (emmu-direct-arena-flags a) slot
                                (bitwise-ior +emmu-direct-flag-phys-pinned+
                                             +emmu-direct-flag-dred-alive+))
                (u64vector-set! (emmu-direct-arena-dred-inval a) slot 0)
                (u64vector-set! (emmu-direct-arena-routing-sketch a) slot 0)
                (atomic-fence (memory-order release))
                (u32vector-set! seq-v slot even-v)
                (atomic-fxbox-set! sbox even-v (memory-order release))
                ng))))))))

;; Atomic seqlock slot eviction: marks Plane-A invalidated (bit1=1) and scrubs
;; domain, generation, flags, and thermodynamic phase to FREE.
(def (emmu-evict-slot-direct! a (slot : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-arena-closed-direct? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a)))
    0
    (%with-arena-lock-fast a
      (if (emmu-arena-closed-direct? a)
        0
        (let* ((seq-v (emmu-direct-arena-seq-ver a))
               (sbox  (vector-ref (emmu-direct-arena-seq-boxes a) slot))
               (seq0  (atomic-fxbox-ref sbox (memory-order relaxed)))
               (base  (bitwise-and seq0 #xFFFFFFFC))
               (odd-v (bitwise-ior base 3))
               (inv-v (bitwise-ior (bitwise-and (+ base 4) #xFFFFFFFF) 2)))
          (atomic-fxbox-set! sbox odd-v (memory-order release))
          (u32vector-set! seq-v slot odd-v)
          (atomic-fence (memory-order release))
          (u32vector-set! (emmu-direct-arena-epoch-gen a) slot 0)
          (u32vector-set! (emmu-direct-arena-domain-tag a) slot 0)
          (u32vector-set! (emmu-direct-arena-token-len a) slot 0)
          (u32vector-set! (emmu-direct-arena-max-rho-q16 a) slot 0)
          (u32vector-set! (emmu-direct-arena-flags a) slot 0)
          (u8vector-set!  (emmu-direct-arena-thermo-phase a) slot +emmu-direct-phase-free+)
          (f32vector-set! (emmu-direct-arena-shadow-price a) slot 0.0)
          (u64vector-set! (emmu-direct-arena-dred-inval a) slot 1)
          (u64vector-set! (emmu-direct-arena-routing-sketch a) slot 0)
          (atomic-fence (memory-order release))
          (u32vector-set! seq-v slot inv-v)
          (atomic-fxbox-set! sbox inv-v (memory-order release))
          1)))))

;; Truly lock-free P-core Plane-A seqlock reader (zero mutex, zero closures).
(def (emmu-pcore-read-direct a (slot : :fixnum) (req-domain : :fixnum)
                             (max-retries : :fixnum) out-sp out-meta4)
  (if (or (not (emmu-direct-arena? a))
          (emmu-arena-closed-direct? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (fx<= req-domain 0)
          (not (u8vector? out-sp))
          (fx< (u8vector-length out-sp) 32)
          (not (u32vector? out-meta4))
          (fx< (u32vector-length out-meta4) 4))
    0
    (let* ((sbox  (vector-ref (emmu-direct-arena-seq-boxes a) slot))
           (limit (fxmax 1 (fxmin 64 max-retries)))
           (hsp   (emmu-direct-arena-h-spine a))
           (gen-v (emmu-direct-arena-epoch-gen a))
           (dom-v (emmu-direct-arena-domain-tag a))
           (tok-v (emmu-direct-arena-token-len a))
           (rho-v (emmu-direct-arena-max-rho-q16 a)))
      (let retry ((attempt 0))
        (if (or (fx>= attempt limit) (emmu-arena-closed-direct? a))
          0
          (let ((s1 (atomic-fxbox-ref sbox (memory-order acquire))))
            (cond
              ((not (= (bitwise-and s1 1) 0))
               (host-thread-yield!)
               (retry (fx+ attempt 1)))
              ((not (= (bitwise-and s1 2) 0))
               0)
              (else
               (let ((gen (u32vector-ref gen-v slot))
                     (dom (u32vector-ref dom-v slot))
                     (tkl (u32vector-ref tok-v slot))
                     (rho (u32vector-ref rho-v slot)))
                 (if (or (fx= gen 0) (not (fx= dom req-domain)))
                   (begin
                     (atomic-fence (memory-order acquire))
                     (if (fx= s1 (atomic-fxbox-ref sbox (memory-order acquire)))
                       0
                       (begin (host-thread-yield!) (retry (fx+ attempt 1)))))
                   (begin
                     (subu8vector-move! hsp (fx* slot 32) (fx+ (fx* slot 32) 32) out-sp 0)
                     (atomic-fence (memory-order acquire))
                     (let ((s2 (atomic-fxbox-ref sbox (memory-order acquire))))
                       (if (and (fx= s1 s2) (not (emmu-arena-closed-direct? a)))
                         (begin
                           (u32vector-set! out-meta4 0 gen)
                           (u32vector-set! out-meta4 1 dom)
                           (u32vector-set! out-meta4 2 tkl)
                           (u32vector-set! out-meta4 3 rho)
                           1)
                         (begin
                           (host-thread-yield!)
                           (retry (fx+ attempt 1))))))))))))))))

(def (emmu-pricing-sweep-direct! a (slot : :fixnum) (flops-k : :fixnum)
                                 (work-us : :fixnum) (bytes : :fixnum)
                                 (decay : :flonum) (gamma : :flonum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (fx< flops-k 0)
          (not (%emmu-u32-exact? work-us))
          (fx< bytes 0)
          (not (%emmu-finite-fl? decay))
          (not (%emmu-finite-fl? gamma)))
    0
    (%with-arena-lock-fast a
      (if (or (emmu-direct-arena-closed? a)
              (fx= (u8vector-ref (emmu-direct-arena-thermo-phase a) slot) +emmu-direct-phase-free+))
        0
        (begin
          (u32vector-set! (emmu-direct-arena-verified-us a) slot work-us)
          (f32vector-set! (emmu-direct-arena-shadow-price a) slot
                          (%shadow-price-f32 flops-k work-us bytes decay gamma))
          1)))))

(def (emmu-dred-invalidate-direct! a (slot : :fixnum) (dred-epoch : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-arena-closed-direct? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (not (%emmu-u32-exact? dred-epoch)))
    0
    (%with-arena-lock-fast a
      (let* ((seq-v (emmu-direct-arena-seq-ver a))
             (sbox  (vector-ref (emmu-direct-arena-seq-boxes a) slot))
             (seq0  (atomic-fxbox-ref sbox (memory-order relaxed))))
        (if (or (emmu-arena-closed-direct? a) (not (= (bitwise-and seq0 1) 0)))
          0
          (let ((base  (bitwise-and seq0 #xFFFFFFFC))
                (fl    (u32vector-ref (emmu-direct-arena-flags a) slot)))
            (let ((odd-v (bitwise-ior base 3))
                  (inv-v (bitwise-ior (bitwise-and (+ base 4) #xFFFFFFFF) 2)))
              (atomic-fxbox-set! sbox odd-v (memory-order release))
              (u32vector-set! seq-v slot odd-v)
              (atomic-fence (memory-order release))
              (u64vector-set! (emmu-direct-arena-dred-inval a) slot 1)
              (u32vector-set! (emmu-direct-arena-flags a) slot
                              (bitwise-and fl (bitwise-not
                                                (bitwise-ior +emmu-direct-flag-dred-alive+
                                                             +emmu-direct-flag-verified+
                                                             +emmu-direct-flag-phys-pinned+))))
              (u32vector-set! (emmu-direct-arena-dred-epoch a) slot dred-epoch)
              (atomic-fence (memory-order release))
              (u32vector-set! seq-v slot inv-v)
              (atomic-fxbox-set! sbox inv-v (memory-order release))
              1)))))))

(def (emmu-verify-milestone-direct! a (slot : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a)))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        0
        (let ((ph (u8vector-ref (emmu-direct-arena-thermo-phase a) slot))
              (fl (u32vector-ref (emmu-direct-arena-flags a) slot)))
          (if (or (not (fx= ph +emmu-direct-phase-liquid+))
                  (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))
            0
            (begin
              (u32vector-set! (emmu-direct-arena-flags a) slot
                              (bitwise-ior fl +emmu-direct-flag-verified+))
              1)))))))

(def (emmu-symbolic-escape-direct! a (slot : :fixnum)
                                   (idwr-halt-confirmed : :fixnum)
                                   (nvme-block-id : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (not (%emmu-u32-exact? nvme-block-id)))
    0
    (%with-arena-lock-fast a
      (if (or (emmu-direct-arena-closed? a)
              (not (fx= (emmu-direct-arena-quarantined a) 0)))
        0
        (let* ((ph (u8vector-ref (emmu-direct-arena-thermo-phase a) slot))
               (fl (u32vector-ref (emmu-direct-arena-flags a) slot))
               (alive? (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0)))
               (ver?   (not (= (bitwise-and fl +emmu-direct-flag-verified+) 0))))
          (if (and alive?
                   ver?
                   (fx= ph +emmu-direct-phase-liquid+)
                   (not (fx= idwr-halt-confirmed 0)))
            (begin
              (u32vector-set! (emmu-direct-arena-phys-slab-id a) slot nvme-block-id)
              (u8vector-set!  (emmu-direct-arena-thermo-phase a) slot +emmu-direct-phase-symbolic+)
              (u32vector-set! (emmu-direct-arena-flags a) slot
                              (bitwise-and fl (bitwise-not +emmu-direct-flag-phys-pinned+)))
              1)
            0))))))

(def (emmu-deterministic-recall-direct! a (slot : :fixnum) expected-h-spine
                                        (restored-slab-id : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (not (u8vector? expected-h-spine))
          (fx< (u8vector-length expected-h-spine) 32)
          (not (%emmu-u32-exact? restored-slab-id)))
    0
    (%with-arena-lock-fast a
      (if (emmu-arena-closed-direct? a)
        0
        (let ((s0 (u32vector-ref (emmu-direct-arena-seq-ver a) slot))
              (ph (u8vector-ref (emmu-direct-arena-thermo-phase a) slot))
              (fl (u32vector-ref (emmu-direct-arena-flags a) slot)))
          (if (and (= (bitwise-and s0 3) 0)
                   (fx= ph +emmu-direct-phase-symbolic+)
                   (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))
                   (%u8-slice-eq? (emmu-direct-arena-h-spine a) (fx* slot 32)
                                  expected-h-spine 0 32))
            (begin
              (u32vector-set! (emmu-direct-arena-phys-slab-id a) slot restored-slab-id)
              (u8vector-set!  (emmu-direct-arena-thermo-phase a) slot +emmu-direct-phase-liquid+)
              (u32vector-set! (emmu-direct-arena-flags a) slot
                              (bitwise-ior fl +emmu-direct-flag-phys-pinned+))
              1)
            0))))))

(def (emmu-cap-suspend-direct a (slot : :fixnum) out-u32-3)
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a))
          (not (u32vector? out-u32-3))
          (fx< (u32vector-length out-u32-3) 3))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        0
        (let ((s0  (u32vector-ref (emmu-direct-arena-seq-ver a) slot))
              (gen (u32vector-ref (emmu-direct-arena-epoch-gen a) slot))
              (dom (u32vector-ref (emmu-direct-arena-domain-tag a) slot))
              (fl  (u32vector-ref (emmu-direct-arena-flags a) slot)))
          (if (or (not (= (bitwise-and s0 3) 0))
                  (fx= gen 0)
                  (fx= dom 0)
                  (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))
            0
            (begin
              (u32vector-set! out-u32-3 0 slot)
              (u32vector-set! out-u32-3 1 gen)
              (u32vector-set! out-u32-3 2 dom)
              1)))))))

(def (emmu-cap-resume-direct a (slot : :fixnum) (cap-gen : :fixnum) (cap-dom : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a)))
    -1
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        -1
        (let ((s0   (u32vector-ref (emmu-direct-arena-seq-ver a) slot))
              (sgen (u32vector-ref (emmu-direct-arena-epoch-gen a) slot))
              (sdom (u32vector-ref (emmu-direct-arena-domain-tag a) slot))
              (fl   (u32vector-ref (emmu-direct-arena-flags a) slot))
              (ph   (u8vector-ref  (emmu-direct-arena-thermo-phase a) slot)))
          (if (and (= (bitwise-and s0 3) 0)
                   (fx> cap-gen 0)
                   (fx> cap-dom 0)
                   (fx= sgen cap-gen)
                   (fx= sdom cap-dom)
                   (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0)))
            ph
            -1))))))

(def (emmu-firewall-rollback-direct! a)
  (if (not (emmu-direct-arena? a))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        1
        (let ((r (fx+ (emmu-direct-arena-consecutive-rollbacks a) 1)))
          (emmu-direct-arena-consecutive-rollbacks-set! a r)
          (when (fx>= r 2)
            (emmu-direct-arena-quarantined-set! a 1))
          (emmu-direct-arena-quarantined a))))))

(def (emmu-firewall-quarantined-direct a)
  (if (not (emmu-direct-arena? a))
    1
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        1
        (emmu-direct-arena-quarantined a)))))

(def (emmu-firewall-reset-direct! a)
  (if (not (emmu-direct-arena? a))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        0
        (begin
          (emmu-direct-arena-quarantined-set! a 0)
          (emmu-direct-arena-consecutive-rollbacks-set! a 0)
          1)))))

;; Truly lock-free P-core Plane-A 128-bit ghost-resonance scan (zero mutex, zero closures).
(def (emmu-ghost-scan-direct a query-sig (req-domain : :fixnum)
                             (max-hamming : :fixnum) out5)
  (if (or (not (emmu-direct-arena? a))
          (emmu-arena-closed-direct? a)
          (not (u8vector? query-sig))
          (fx< (u8vector-length query-sig) 16)
          (fx<= req-domain 0)
          (fx< max-hamming 0)
          (fx> max-hamming +emmu-ghost-max-hamming+)
          (not (u32vector? out5))
          (fx< (u32vector-length out5) 5))
    0
    (let* ((cap    (emmu-direct-arena-capacity a))
           (sboxes (emmu-direct-arena-seq-boxes a))
           (dom-v  (emmu-direct-arena-domain-tag a))
           (gen-v  (emmu-direct-arena-epoch-gen a))
           (gs-v   (emmu-direct-arena-ghost-sig a))
           (q0     (%u8-load-u64-le query-sig 0))
           (q1     (%u8-load-u64-le query-sig 8)))
      (let loop ((i 0) (found 0) (best-slot 0) (best-h 129) (best-gen 0))
        (if (emmu-arena-closed-direct? a)
          0
          (if (fx>= i cap)
            (begin
              (u32vector-set! out5 0 found)
              (u32vector-set! out5 1 best-slot)
              (u32vector-set! out5 2 best-h)
              (u32vector-set! out5 3 best-gen)
              (u32vector-set! out5 4 cap)
              1)
            (let* ((sbox (vector-ref sboxes i))
                   (s1   (atomic-fxbox-ref sbox (memory-order acquire))))
              (if (= (bitwise-and s1 3) 0)
                (let ((dom (u32vector-ref dom-v i))
                      (gen (u32vector-ref gen-v i)))
                  (if (and (fx= dom req-domain) (fx> gen 0))
                    (let ((d (%hamming128-preloaded gs-v (fx* i 16) q0 q1)))
                      (atomic-fence (memory-order acquire))
                      (let ((s2 (atomic-fxbox-ref sbox (memory-order acquire))))
                        (if (and (fx= s1 s2) (not (emmu-arena-closed-direct? a)) (fx<= d max-hamming) (fx< d best-h))
                          (loop (fx+ i 1) 1 i d gen)
                          (loop (fx+ i 1) found best-slot best-h best-gen))))
                    (loop (fx+ i 1) found best-slot best-h best-gen)))
                (loop (fx+ i 1) found best-slot best-h best-gen)))))))))

(def (emmu-vm-record-hit-direct! a (slot : :fixnum) (expert-id : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a)))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        0
        (let* ((sk-v (emmu-direct-arena-routing-sketch a))
               (cur  (u64vector-ref sk-v slot))
               (bit  (arithmetic-shift 1 (bitwise-and expert-id 63))))
          (u64vector-set! sk-v slot (bitwise-ior cur bit))
          1)))))

(def (emmu-arena-routing-sketch a (slot : :fixnum))
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (fx< slot 0)
          (fx>= slot (emmu-direct-arena-capacity a)))
    0
    (%with-arena-lock-fast a
      (if (emmu-direct-arena-closed? a)
        0
        (u64vector-ref (emmu-direct-arena-routing-sketch a) slot)))))

;; Closed-Loop Escape-Velocity Orchestrator (`REQ-EMMU-15..16`):
;; Pure Scheme orchestration calling `Std.Algorithms` `interval-pruner-prune!`
;; (`IntervalBoundPruner.`) — 0 C FFI!
(def (emmu-escape-execute-direct! a s32-slab qg16 qa-f32 p-u32 p-f64
                                  out-kept out-u32-14 out-f64-3)
  (if (or (not (emmu-direct-arena? a))
          (emmu-direct-arena-closed? a)
          (not (u32vector? p-u32)) (fx< (u32vector-length p-u32) 18)
          (not (f64vector? p-f64)) (fx< (f64vector-length p-f64) 3)
          (not (u32vector? out-u32-14)) (fx< (u32vector-length out-u32-14) 14)
          (not (f64vector? out-f64-3)) (fx< (f64vector-length out-f64-3) 3))
    0
    (let* ((req-dom      (u32vector-ref p-u32 0))
           (slot         (u32vector-ref p-u32 1))
           (req-fast     (u32vector-ref p-u32 2))
           (allow-b      (u32vector-ref p-u32 3))
           (allow-a      (u32vector-ref p-u32 4))
           (req-w        (u32vector-ref p-u32 5))
           (is-moe       (u32vector-ref p-u32 6))
           (moe-k        (u32vector-ref p-u32 7))
           (moe-uniq     (u32vector-ref p-u32 8))
           (exp-acc      (u32vector-ref p-u32 9))
           (b-shared     (* (u32vector-ref p-u32 10) 1024))
           (b-expert     (* (u32vector-ref p-u32 11) 1024))
           (total-toks   (u32vector-ref p-u32 12))
           (cand-elide   (u32vector-ref p-u32 13))
           (cand-jump    (u32vector-ref p-u32 14))
           (pf-total     (u32vector-ref p-u32 15))
           (pf-reused    (u32vector-ref p-u32 16))
           (s32-nblocks  (u32vector-ref p-u32 17))
           (s32-nsink    (if (fx> (u32vector-length p-u32) 18) (u32vector-ref p-u32 18) 4))
           (s32-nlocal   (if (fx> (u32vector-length p-u32) 19) (u32vector-ref p-u32 19) 32))
           (s32-thresh   (f64vector-ref p-f64 0))
           (cal-raw-tps  (f64vector-ref p-f64 1))
           (tgt-eff-tps  (f64vector-ref p-f64 2)))
      (if (or (fx<= req-dom 0) (fx<= total-toks 0)
              (not (%emmu-finite-fl? s32-thresh))
              (not (%emmu-finite-fl? cal-raw-tps))
              (not (%emmu-finite-fl? tgt-eff-tps))
              (fl<= cal-raw-tps 0.0)
              (fl< tgt-eff-tps 0.0))
        0
        (let* ((t0 (host-clock-now-s))
               ;; 1-2. Single atomic Plane-A + Firewall + Verified snapshot (eliminates 4-lock TOCTOU!)
               (snap (%with-arena-lock-fast a
                       (if (emmu-direct-arena-closed? a)
                         (vector 1 0 0 0)
                         (let* ((q   (emmu-direct-arena-quarantined a))
                                (cap (emmu-direct-arena-capacity a)))
                           (if (or (fx< slot 0) (fx>= slot cap))
                             (vector q 0 0 0)
                             (let* ((s0  (u32vector-ref (emmu-direct-arena-seq-ver a) slot))
                                    (gen (u32vector-ref (emmu-direct-arena-epoch-gen a) slot))
                                    (dom (u32vector-ref (emmu-direct-arena-domain-tag a) slot))
                                    (fl  (u32vector-ref (emmu-direct-arena-flags a) slot))
                                    (ok? (and (= (bitwise-and s0 3) 0)
                                              (fx> gen 0)
                                              (fx= dom req-dom)
                                              (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))))
                                    (ver (if (and ok? (not (= (bitwise-and fl +emmu-direct-flag-verified+) 0))) 1 0)))
                               (vector q (if ok? 1 0) (if ok? 1 0) ver)))))))
               (quar        (vector-ref snap 0))
               (eff-fast    (if (and (not (fx= req-fast 0)) (fx= quar 0)) 1 0))
               (slot-ok     (vector-ref snap 1))
               (tenant-ok   (vector-ref snap 2))
               (dred-clean  slot-ok)
               (verified-ms (vector-ref snap 3))
               ;; 3. 128-bit Ghost-Resonance scan
               (ghost-hit
                (if (and (u8vector? qg16) (fx>= (u8vector-length qg16) 16))
                  (let ((gout (make-u32vector 5 0)))
                    (if (and (fx= (emmu-ghost-scan-direct a qg16 req-dom 32 gout) 1)
                             (not (fx= (u32vector-ref gout 0) 0)))
                      1 0))
                  0))
               ;; 4. Columnar Super32 NEON exact attention block pruning
               (s32-elig 0)
               (s32-pruned 0)
               (s32-kept 0)
               (s32-ok
                (if (and s32-slab (f32vector? qa-f32) (fx> (f32vector-length qa-f32) 0)
                         (u32vector? out-kept) (fx> s32-nblocks 0)
                         (fx>= (u32vector-length out-kept) s32-nblocks))
                  (let ((ps5 (make-u32vector 5 0)))
                    (if (fx= (interval-pruner-prune!
                              s32-slab qa-f32 s32-nblocks req-dom
                              s32-nsink s32-nlocal s32-thresh out-kept ps5)
                             1)
                      (begin
                        (set! s32-elig   (u32vector-ref ps5 1))
                        (set! s32-kept   (u32vector-ref ps5 2))
                        (set! s32-pruned (u32vector-ref ps5 3))
                        #t)
                      #f))
                  #t)))
          (if (not s32-ok)
            0
            (let* (;; 5. MoE-bounded CopySpec draft window
                   (w0 (smt-choose-draft-len req-w +smt-index-max-draft+
                                             (if (fx= is-moe 0) 0 1)
                                             b-shared b-expert moe-uniq moe-k
                                             (if (fx> exp-acc 0) exp-acc 1)))
                   (chosen-w (if (fx= w0 0) 1 w0))
                   ;; 6. Formally verified Plane-B & Plane-A admission
                   (can-b (and (not (fx= allow-b 0))
                               (fx= verified-ms 1)
                               (fx= quar 0)
                               (fx= dred-clean 1)
                               (fx= tenant-ok 1)
                               (fx= eff-fast 1)))
                   (can-a (and (not (fx= allow-a 0))
                               (fx= dred-clean 1)
                               (fx= tenant-ok 1)
                               (fx>= chosen-w 1)
                               (fx<= chosen-w +smt-index-max-draft+)))
                   (elided (if can-b cand-elide 0))
                   (jump   (if can-a cand-jump 0))
                   (saved  (fx+ elided jump))
                   (resid  (if (fx> total-toks saved) (fx- total-toks saved) 1))
                   ;; 7. Honest dual-metric accounting
                   (ctrl-us (fl* (fl- (host-clock-now-s) t0) 1e6))
                   (neural-s (fl/ (exact->inexact resid) cal-raw-tps))
                   (tot-s    (fl+ neural-s (fl* ctrl-us 1e-6)))
                   (emitted  (if (fx> total-toks elided) (fx- total-toks elided) 1))
                   (raw-tps  (fl/ (exact->inexact emitted) tot-s))
                   (eff-tps  (fl/ (exact->inexact total-toks) tot-s))
                   (pf-bps   (if (fx> pf-total 0)
                               (quotient (* (fxmin pf-reused pf-total) 10000) pf-total)
                               0))
                   (admitted (if (and (fx= tenant-ok 1) (fx= dred-clean 1)) 1 0))
                   (ev-met   (if (and (fx= admitted 1) (fl>= eff-tps tgt-eff-tps)) 1 0)))
              (u32vector-set! out-u32-14 0  admitted)
              (u32vector-set! out-u32-14 1  eff-fast)
              (u32vector-set! out-u32-14 2  (if can-b 1 0))
              (u32vector-set! out-u32-14 3  (if can-a 1 0))
              (u32vector-set! out-u32-14 4  chosen-w)
              (u32vector-set! out-u32-14 5  elided)
              (u32vector-set! out-u32-14 6  jump)
              (u32vector-set! out-u32-14 7  resid)
              (u32vector-set! out-u32-14 8  pf-bps)
              (u32vector-set! out-u32-14 9  s32-elig)
              (u32vector-set! out-u32-14 10 s32-pruned)
              (u32vector-set! out-u32-14 11 s32-kept)
              (u32vector-set! out-u32-14 12 ev-met)
              (u32vector-set! out-u32-14 13 ghost-hit)
              (f64vector-set! out-f64-3 0 raw-tps)
              (f64vector-set! out-f64-3 1 eff-tps)
              (f64vector-set! out-f64-3 2 ctrl-us)
              1)))))))

(.def (EpistemicArenaContract. self)
  contract-version:    'runtime-emmu-epistemic-arena-contract
  max-capacity:        +emmu-max-capacity+
  ghost-max-hamming:   +emmu-ghost-max-hamming+
  quarantine-threshold: 2
  disjoint-planes?:    #t)

(force-object EpistemicArenaContract.)

(def (epistemic-arena-sealed?) => :boolean
  (and (eq? (.@ EpistemicArenaContract. contract-version) 'runtime-emmu-epistemic-arena-contract)
       (fx= (.@ EpistemicArenaContract. max-capacity) +emmu-max-capacity+)
       (fx= (.@ EpistemicArenaContract. ghost-max-hamming) +emmu-ghost-max-hamming+)
       (fx= (.@ EpistemicArenaContract. quarantine-threshold) 2)
       (eq? (.@ EpistemicArenaContract. disjoint-planes?) #t)))
