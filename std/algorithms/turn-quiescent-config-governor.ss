;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Std.Algorithms
;;; Feature:   TurnQuiescentConfigGovernor
;;;
;;; `Std.Types` `define-still-slab-schema` + `Std.Contracts` CLOS-MOP &
;;; `ReactiveConfigLensMixin.` Turn-Quiescent Config Governance,
;;; Watermark-Guarded GDN Pool Shrink & Shadow-Isolated Evolution Fence
;;; (`std/algorithms/turn-quiescent-config-governor.ss`).
;;;
;;; Built on top-level `Std` domains:
;;;   - `Std.Types` (`define-still-slab-schema`): Gambit 8B header-padded 128B
;;;     cache-line-aligned immortal `still` slab, compile-time 60-bit unboxed
;;;     fixnum field macros, automatic `StillSlabIface` + `:std/iter` `Iterable`.
;;;   - `Std.Contracts` (`define-poo-engine` inheriting `ReactiveConfigLensMixin.`,
;;;     CLOS `contract-and`, `policy-append`, 2-arg `engine-specialize`).
;;; Strictly ZERO C11 FFI imports, ZERO manual integer word offsets.

(declare (not safe) (block))

(import :std/interface
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects)

(export
  +TQCE-MAX-HOST-JITTER-PCT+
  +TQCE-MAX-GDN-SLOT-CAP+
  +TQCE-SLAB-WORDS+
  +TQCE-PROJ-DISABLED+
  +TQCE-PROJ-DFA+
  +TQCE-PROJ-DECISION-HEAD+
  +TQCE-PROJ-TOOL-BOUNDARY+
  (struct-out turn-config-cell-slab)
  TurnConfigCellSchema.
  turn-config-fence-create
  turn-config-fence?
  turn-config-fence-active-gen
  turn-config-fence-effective-gen
  turn-config-fence-pinned-gen
  turn-config-fence-soft-limit
  turn-config-fence-phys-cap
  turn-config-fence-pinned-mask
  turn-config-fence-turn-active?
  turn-config-fence-pinned-waves
  turn-config-fence-think-open?
  turn-config-fence-staged-tools
  turn-config-fence-pending?
  turn-config-fence-pending-from-operator?
  turn-config-fence-active-thinking?
  turn-config-fence-pinned-thinking?
  turn-config-fence-active-proj-mode
  turn-config-fence-pinned-proj-mode
  turn-config-fence-open-turn!
  turn-config-fence-stage-tool!
  turn-config-fence-close-think!
  turn-config-fence-close-turn!
  turn-config-fence-apply-reload!
  turn-config-fence-begin-shadow!
  turn-config-fence-finalize-shadow!
  turn-config-fence-alloc-gdn-slot!
  turn-config-fence-release-gdn-slot!
  turn-config-fence-draining-pinned-count
  turn-config-fence-safe?
  turn-config-fence-stats
  TurnQuiescentConfigFence.
  TurnQuiescentConfigEngine.)

(def +TQCE-MAX-HOST-JITTER-PCT+ 15)
(def +TQCE-MAX-GDN-SLOT-CAP+ 32)
(def +TQCE-SLAB-WORDS+ 16)

(def +TQCE-PROJ-DISABLED+ 0)
(def +TQCE-PROJ-DFA+ 1)
(def +TQCE-PROJ-DECISION-HEAD+ 2)
(def +TQCE-PROJ-TOOL-BOUNDARY+ 3)

;; Compile-time 128B cache-line-aligned immortal `still` slab (`Std.Types`):
;; 16 x 60-bit unboxed Gambit fixnum fields, zero manual word indices `0..15`.
(define-still-slab-schema turn-config-cell
  (feature: 'turn-quiescent-config-governor)
  (implementation: 'immortal-still-turn-quiescent-config-and-shadow-evolution-fence)
  (cacheline-bytes: 128)
  (fields:
    (live-gen             60)
    (pinned-turn-gen      60)
    (pending-gen          60)
    (phys-slot-cap        16)
    (soft-slot-limit      16)
    (pending-gdn-target   16)
    (pinned-gdn-mask      32)
    (staged-tools-mask    32)
    (packed-flags         32)
    (shadow-base-gen      60)
    (shadow-jitter-pct    16)
    (reloads-applied      60)
    (reloads-deferred     60)
    (shadow-cas-conflicts 60)
    (shadow-rejected      60)
    (violation-packed     60)))

(defrules %tq-get ()
  ((_ slab ref-mac)
   (let ((v (turn-config-cell-slab-vec slab))
         (b (turn-config-cell-slab-pad slab)))
     (:- (ref-mac v b) :fixnum))))

(defrules %tq-put! ()
  ((_ slab set-mac val)
   (let ((v (turn-config-cell-slab-vec slab))
         (b (turn-config-cell-slab-pad slab)))
     (set-mac v b val))))

(defrules %tq-bit? ()
  ((_ flags bit) (not (##fx= (##fxand flags (##fxarithmetic-shift-left 1 bit)) 0))))

(defrules %tq-set-bit ()
  ((_ flags bit on?)
   (let ((m (##fxarithmetic-shift-left 1 bit)))
     (if on?
       (##fxior flags m)
       (##fxand flags (##fxnot m))))))

(defrules %tq-get-nibble ()
  ((_ flags shift) (##fxand (##fxarithmetic-shift-right flags shift) #xF)))

(defrules %tq-set-nibble ()
  ((_ flags shift val)
   (##fxior (##fxand flags (##fxnot (##fxarithmetic-shift-left #xF shift)))
            (##fxarithmetic-shift-left (##fxand val #xF) shift))))

(def (%tq-clamp-cap (n : :fixnum)) => :fixnum
  (if (##fx<= n 0)
    1
    (if (##fx> n +TQCE-MAX-GDN-SLOT-CAP+) +TQCE-MAX-GDN-SLOT-CAP+ n)))

(def (%tq-clamp-soft (req : :fixnum) (phys-cap : :fixnum)) => :fixnum
  (if (##fx<= req 0)
    1
    (if (##fx> req phys-cap) phys-cap req)))

(def (turn-config-fence-create (phys-slot-cap : :fixnum := 8)
                               (enable-thinking? : :boolean := #t)
                               (proj-mode : :fixnum := +TQCE-PROJ-DFA+))
  (let* ((cap  (##fxmax 1 (%tq-clamp-cap phys-slot-cap)))
         (slab (make-turn-config-cell-slab 1))
         (v    (turn-config-cell-slab-vec slab))
         (b    (turn-config-cell-slab-pad slab))
         (pm   (##fxand proj-mode #x3))
         (fl   0))
    (set! fl (%tq-set-bit fl 0 enable-thinking?))
    (set! fl (%tq-set-bit fl 1 enable-thinking?))
    (set! fl (%tq-set-bit fl 2 enable-thinking?))
    (set! fl (%tq-set-nibble fl 12 pm))
    (set! fl (%tq-set-nibble fl 16 pm))
    (set! fl (%tq-set-nibble fl 20 pm))
    (turn-config-cell-live-gen-set! v b 1)
    (turn-config-cell-pinned-turn-gen-set! v b 1)
    (turn-config-cell-pending-gen-set! v b 0)
    (turn-config-cell-phys-slot-cap-set! v b cap)
    (turn-config-cell-soft-slot-limit-set! v b cap)
    (turn-config-cell-pending-gdn-target-set! v b cap)
    (turn-config-cell-packed-flags-set! v b fl)
    slab))

(def (turn-config-fence? x) => :boolean
  (turn-config-cell-slab? x))

(def (%tq-effective-gen v b) => :fixnum
  (let ((fl (:- (turn-config-cell-packed-flags-ref v b) :fixnum)))
    (if (%tq-bit? fl 5)
      (:- (turn-config-cell-pending-gen-ref v b) :fixnum)
      (:- (turn-config-cell-live-gen-ref v b) :fixnum))))

(def (turn-config-fence-active-gen s) => :fixnum (%tq-get s turn-config-cell-live-gen-ref))
(def (turn-config-fence-effective-gen s) => :fixnum
  (%tq-effective-gen (turn-config-cell-slab-vec s) (turn-config-cell-slab-pad s)))
(def (turn-config-fence-pinned-gen s) => :fixnum (%tq-get s turn-config-cell-pinned-turn-gen-ref))
(def (turn-config-fence-phys-cap s) => :fixnum (%tq-get s turn-config-cell-phys-slot-cap-ref))
(def (turn-config-fence-soft-limit s) => :fixnum (%tq-get s turn-config-cell-soft-slot-limit-ref))
(def (turn-config-fence-pinned-mask s) => :fixnum (%tq-get s turn-config-cell-pinned-gdn-mask-ref))
(def (turn-config-fence-staged-tools s) => :fixnum (%tq-get s turn-config-cell-staged-tools-mask-ref))

(def (turn-config-fence-active-thinking? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 0))
(def (turn-config-fence-pinned-thinking? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 1))
(def (turn-config-fence-turn-active? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 3))
(def (turn-config-fence-pinned-waves s) => :fixnum
  (%tq-get-nibble (%tq-get s turn-config-cell-packed-flags-ref) 24))
(def (turn-config-fence-think-open? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 4))
(def (turn-config-fence-pending? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 5))
(def (turn-config-fence-pending-from-operator? s) => :boolean
  (%tq-bit? (%tq-get s turn-config-cell-packed-flags-ref) 9))
(def (turn-config-fence-active-proj-mode s) => :fixnum
  (%tq-get-nibble (%tq-get s turn-config-cell-packed-flags-ref) 12))
(def (turn-config-fence-pinned-proj-mode s) => :fixnum
  (%tq-get-nibble (%tq-get s turn-config-cell-packed-flags-ref) 16))

(def (turn-config-fence-open-turn! s) => :boolean
  (let* ((v     (turn-config-cell-slab-vec s))
         (b     (turn-config-cell-slab-pad s))
         (fl    (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
         (waves (%tq-get-nibble fl 24)))
    (cond
      ((%tq-bit? fl 3)
       (if (##fx>= waves 4)
         #f
         (begin
           (turn-config-cell-packed-flags-set! v b (%tq-set-nibble fl 24 (##fx+ waves 1)))
           #t)))
      (else
       (let* ((live-th (%tq-bit? fl 0))
              (live-pm (%tq-get-nibble fl 12))
              (nfl     (%tq-set-bit fl 3 #t)))
         (set! nfl (%tq-set-bit nfl 1 live-th))
         (set! nfl (%tq-set-bit nfl 4 live-th))
         (set! nfl (%tq-set-nibble nfl 16 live-pm))
         (set! nfl (%tq-set-nibble nfl 24 1))
         (turn-config-cell-pinned-turn-gen-set!
           v b (:- (turn-config-cell-live-gen-ref v b) :fixnum))
         (turn-config-cell-staged-tools-mask-set! v b 0)
         (turn-config-cell-packed-flags-set! v b nfl)
         #t)))))

(def (turn-config-fence-stage-tool! s (tool-bit : :fixnum)) => :boolean
  (let* ((v  (turn-config-cell-slab-vec s))
         (b  (turn-config-cell-slab-pad s))
         (fl (:- (turn-config-cell-packed-flags-ref v b) :fixnum)))
    (if (not (%tq-bit? fl 3))
      #f
      (let* ((bit (##fxand tool-bit 31))
             (msk (##fxior (:- (turn-config-cell-staged-tools-mask-ref v b) :fixnum)
                           (##fxarithmetic-shift-left 1 bit))))
        (turn-config-cell-staged-tools-mask-set! v b msk)
        #t))))

(def (turn-config-fence-close-think! s) => :boolean
  (let* ((v     (turn-config-cell-slab-vec s))
         (b     (turn-config-cell-slab-pad s))
         (fl    (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
         (waves (%tq-get-nibble fl 24)))
    (if (or (not (%tq-bit? fl 3))
            (not (%tq-bit? fl 4))
            (not (##fx= waves 1)))
      #f
      (begin
        (turn-config-cell-packed-flags-set! v b (%tq-set-bit fl 4 #f))
        #t))))

(def (turn-config-fence-close-turn! s) => :boolean
  (let* ((v     (turn-config-cell-slab-vec s))
         (b     (turn-config-cell-slab-pad s))
         (fl    (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
         (waves (%tq-get-nibble fl 24)))
    (cond
      ((or (not (%tq-bit? fl 3)) (##fx<= waves 0))
       #f)
      ((##fx> waves 1)
       (turn-config-cell-packed-flags-set! v b (%tq-set-nibble fl 24 (##fx- waves 1)))
       #t)
      ((%tq-bit? fl 4)
       #f)
      (else
       (let ((nfl (%tq-set-nibble (%tq-set-bit fl 3 #f) 24 0)))
         (set! nfl (%tq-set-bit nfl 9 #f))
         (turn-config-cell-staged-tools-mask-set! v b 0)
         (if (%tq-bit? nfl 5)
           (let* ((pgen (:- (turn-config-cell-pending-gen-ref v b) :fixnum))
                  (pth  (%tq-bit? nfl 2))
                  (ppm  (%tq-get-nibble nfl 20))
                  (pcap (%tq-clamp-soft (:- (turn-config-cell-pending-gdn-target-ref v b) :fixnum)
                                        (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))))
             (set! nfl (%tq-set-bit nfl 0 pth))
             (set! nfl (%tq-set-bit nfl 1 pth))
             (set! nfl (%tq-set-bit nfl 5 #f))
             (set! nfl (%tq-set-nibble nfl 12 ppm))
             (set! nfl (%tq-set-nibble nfl 16 ppm))
             (turn-config-cell-live-gen-set! v b pgen)
             (turn-config-cell-pinned-turn-gen-set! v b pgen)
             (turn-config-cell-soft-slot-limit-set! v b pcap)
             (turn-config-cell-packed-flags-set! v b nfl)
             (turn-config-cell-reloads-applied-set!
               v b (##fx+ (:- (turn-config-cell-reloads-applied-ref v b) :fixnum) 1))
             #t)
           (begin
             (turn-config-cell-packed-flags-set! v b nfl)
             #t)))))))

(def (%tq-apply-reload-impl! s
                             (enable-thinking? : :boolean)
                             (proj-mode : :fixnum)
                             (gdn-target : :fixnum)
                             (from-operator? : :boolean))
  (let* ((v       (turn-config-cell-slab-vec s))
         (b       (turn-config-cell-slab-pad s))
         (fl      (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
         ;; Advance strictly beyond `effective-gen` (`pending-gen` when staged, else `live-gen`)
         ;; so consecutive mid-turn reloads are strictly monotone and visible to shadow CAS.
         (next-g  (##fx+ (%tq-effective-gen v b) 1))
         (pm      (##fxand proj-mode #x3))
         (clamped (%tq-clamp-soft gdn-target (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))))
    (if (%tq-bit? fl 3)
      (let ((nfl (%tq-set-bit fl 2 enable-thinking?)))
        (set! nfl (%tq-set-bit nfl 5 #t))
        (set! nfl (%tq-set-bit nfl 9 from-operator?))
        (set! nfl (%tq-set-nibble nfl 20 pm))
        (turn-config-cell-pending-gen-set! v b next-g)
        (turn-config-cell-pending-gdn-target-set! v b clamped)
        (turn-config-cell-packed-flags-set! v b nfl)
        (turn-config-cell-reloads-deferred-set!
          v b (##fx+ (:- (turn-config-cell-reloads-deferred-ref v b) :fixnum) 1))
        'deferred)
      (let ((nfl (%tq-set-bit fl 0 enable-thinking?)))
        (set! nfl (%tq-set-bit nfl 1 enable-thinking?))
        (set! nfl (%tq-set-bit nfl 5 #f))
        (set! nfl (%tq-set-bit nfl 9 #f))
        (set! nfl (%tq-set-nibble nfl 12 pm))
        (set! nfl (%tq-set-nibble nfl 16 pm))
        (turn-config-cell-live-gen-set! v b next-g)
        (turn-config-cell-pinned-turn-gen-set! v b next-g)
        (turn-config-cell-soft-slot-limit-set! v b clamped)
        (turn-config-cell-packed-flags-set! v b nfl)
        (turn-config-cell-reloads-applied-set!
          v b (##fx+ (:- (turn-config-cell-reloads-applied-ref v b) :fixnum) 1))
        'applied))))

(def (turn-config-fence-apply-reload! s
                                      (enable-thinking? : :boolean)
                                      (proj-mode : :fixnum)
                                      (gdn-target : :fixnum))
  (%tq-apply-reload-impl! s enable-thinking? proj-mode gdn-target #t))

(def (turn-config-fence-begin-shadow! s
                                      (verified? : :boolean)
                                      (jitter-pct : :fixnum)
                                      (pareto-gain? : :boolean)) => :fixnum
  (let* ((v      (turn-config-cell-slab-vec s))
         (b      (turn-config-cell-slab-pad s))
         ;; Capture canonical `effective-gen` so mid-turn operator reloads invalidate stale shadow CAS.
         (base-g (%tq-effective-gen v b))
         (fl     (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
         (nfl    (%tq-set-bit fl 6 #t)))
    (set! nfl (%tq-set-bit nfl 7 verified?))
    (set! nfl (%tq-set-bit nfl 8 pareto-gain?))
    (turn-config-cell-packed-flags-set! v b nfl)
    (turn-config-cell-shadow-base-gen-set! v b base-g)
    (turn-config-cell-shadow-jitter-pct-set! v b (##fxmax 0 jitter-pct))
    base-g))

(def (turn-config-fence-finalize-shadow! s
                                         (cand-thinking? : :boolean)
                                         (cand-proj-mode : :fixnum)
                                         (cand-gdn-target : :fixnum))
  (let* ((v  (turn-config-cell-slab-vec s))
         (b  (turn-config-cell-slab-pad s))
         (fl (:- (turn-config-cell-packed-flags-ref v b) :fixnum)))
    (if (not (%tq-bit? fl 6))
      'no-active-shadow
      (let* ((ver?    (%tq-bit? fl 7))
             (gain?   (%tq-bit? fl 8))
             (jit     (:- (turn-config-cell-shadow-jitter-pct-ref v b) :fixnum))
             (base-g  (:- (turn-config-cell-shadow-base-gen-ref v b) :fixnum))
             (eff-g   (%tq-effective-gen v b))
             (op-pnd? (and (%tq-bit? fl 5) (%tq-bit? fl 9)))
             (cleared (%tq-set-bit fl 6 #f)))
        (turn-config-cell-packed-flags-set! v b cleared)
        (cond
          ((not (##fx= base-g eff-g))
           (turn-config-cell-shadow-cas-conflicts-set!
             v b (##fx+ (:- (turn-config-cell-shadow-cas-conflicts-ref v b) :fixnum) 1))
           'stale-base-gen-conflict)
          (op-pnd?
           (turn-config-cell-shadow-cas-conflicts-set!
             v b (##fx+ (:- (turn-config-cell-shadow-cas-conflicts-ref v b) :fixnum) 1))
           'operator-pending-conflict)
          ((or (not ver?) (##fx> jit +TQCE-MAX-HOST-JITTER-PCT+) (not gain?))
           (turn-config-cell-shadow-rejected-set!
             v b (##fx+ (:- (turn-config-cell-shadow-rejected-ref v b) :fixnum) 1))
           'rejected-unsafe)
          (else
           (%tq-apply-reload-impl!
             s cand-thinking? cand-proj-mode cand-gdn-target #f)))))))

(def (turn-config-fence-alloc-gdn-slot! s (slot : :fixnum)) => :boolean
  (let* ((v    (turn-config-cell-slab-vec s))
         (b    (turn-config-cell-slab-pad s))
         (soft (:- (turn-config-cell-soft-slot-limit-ref v b) :fixnum))
         (msk  (:- (turn-config-cell-pinned-gdn-mask-ref v b) :fixnum)))
    (if (or (##fx< slot 0) (##fx>= slot soft))
      #f
      (let ((bit (##fxarithmetic-shift-left 1 slot)))
        (if (not (##fx= (##fxand msk bit) 0))
          #f
          (begin
            (turn-config-cell-pinned-gdn-mask-set! v b (##fxior msk bit))
            #t))))))

(def (turn-config-fence-release-gdn-slot! s (slot : :fixnum)) => :boolean
  (let* ((v   (turn-config-cell-slab-vec s))
         (b   (turn-config-cell-slab-pad s))
         (cap (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))
         (msk (:- (turn-config-cell-pinned-gdn-mask-ref v b) :fixnum)))
    (if (or (##fx< slot 0) (##fx>= slot cap))
      #f
      (let ((bit (##fxarithmetic-shift-left 1 slot)))
        (if (##fx= (##fxand msk bit) 0)
          #f
          (begin
            (turn-config-cell-pinned-gdn-mask-set! v b (##fxand msk (##fxnot bit)))
            #t))))))

(def (turn-config-fence-draining-pinned-count s) => :fixnum
  (let* ((v    (turn-config-cell-slab-vec s))
         (b    (turn-config-cell-slab-pad s))
         (soft (:- (turn-config-cell-soft-slot-limit-ref v b) :fixnum))
         (cap  (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))
         (msk  (:- (turn-config-cell-pinned-gdn-mask-ref v b) :fixnum)))
    (let lp ((idx soft :- :fixnum) (cnt 0 :- :fixnum)) => :fixnum
      (if (##fx>= idx cap)
        cnt
        (lp (##fx+ idx 1)
            (if (##fx= (##fxand msk (##fxarithmetic-shift-left 1 idx)) 0)
              cnt
              (##fx+ cnt 1)))))))

(def (turn-config-fence-safe? s) => :boolean
  (and (turn-config-cell-slab? s)
       (let* ((v    (turn-config-cell-slab-vec s))
              (b    (turn-config-cell-slab-pad s))
              (lgen (:- (turn-config-cell-live-gen-ref v b) :fixnum))
              (pgen (:- (turn-config-cell-pending-gen-ref v b) :fixnum))
              (viol (:- (turn-config-cell-violation-packed-ref v b) :fixnum))
              (cap  (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))
              (soft (:- (turn-config-cell-soft-slot-limit-ref v b) :fixnum))
              (msk  (:- (turn-config-cell-pinned-gdn-mask-ref v b) :fixnum))
              (fl   (:- (turn-config-cell-packed-flags-ref v b) :fixnum))
              (st   (:- (turn-config-cell-staged-tools-mask-ref v b) :fixnum)))
         (and (##fx= viol 0)
              (##fx>= lgen 1)
              (or (not (%tq-bit? fl 5)) (##fx> pgen lgen))
              (##fx>= cap 1)
              (##fx<= cap +TQCE-MAX-GDN-SLOT-CAP+)
              (##fx>= soft 1)
              (##fx<= soft cap)
              (##fx= (##fxarithmetic-shift-right msk cap) 0)
              (let ((waves (%tq-get-nibble fl 24)))
                (and (##fx<= waves 4)
                     (eq? (%tq-bit? fl 3) (##fx> waves 0))))
              (or (%tq-bit? fl 3)
                  (and (not (%tq-bit? fl 4))
                       (not (%tq-bit? fl 5))
                       (not (%tq-bit? fl 9))
                       (##fx= st 0)))))))

(def (turn-config-fence-stats s)
  (let ((v (turn-config-cell-slab-vec s))
        (b (turn-config-cell-slab-pad s)))
    (.o (live-gen             := (:- (turn-config-cell-live-gen-ref v b) :fixnum))
        (pinned-turn-gen      := (:- (turn-config-cell-pinned-turn-gen-ref v b) :fixnum))
        (pending-gen          := (:- (turn-config-cell-pending-gen-ref v b) :fixnum))
        (phys-slot-cap        := (:- (turn-config-cell-phys-slot-cap-ref v b) :fixnum))
        (soft-slot-limit      := (:- (turn-config-cell-soft-slot-limit-ref v b) :fixnum))
        (pinned-gdn-mask      := (:- (turn-config-cell-pinned-gdn-mask-ref v b) :fixnum))
        (draining-pinned      := (turn-config-fence-draining-pinned-count s))
        (staged-tools-mask    := (:- (turn-config-cell-staged-tools-mask-ref v b) :fixnum))
        (turn-active?         := (turn-config-fence-turn-active? s))
        (think-open?          := (turn-config-fence-think-open? s))
        (has-pending?         := (turn-config-fence-pending? s))
        (reloads-applied      := (:- (turn-config-cell-reloads-applied-ref v b) :fixnum))
        (reloads-deferred     := (:- (turn-config-cell-reloads-deferred-ref v b) :fixnum))
        (shadow-cas-conflicts := (:- (turn-config-cell-shadow-cas-conflicts-ref v b) :fixnum))
        (shadow-rejected      := (:- (turn-config-cell-shadow-rejected-ref v b) :fixnum))
        (violations           := (:- (turn-config-cell-violation-packed-ref v b) :fixnum))
        (safe?                := (turn-config-fence-safe? s)))))

(.def (TurnQuiescentConfigFence. self)
  schema:          TurnConfigCellSchema.
  create:          (lambda ((phys-cap 8) (think? #t) (proj +TQCE-PROJ-DFA+))
                     (turn-config-fence-create phys-cap think? proj))
  open-turn!:      (lambda (v) (turn-config-fence-open-turn! v))
  stage-tool!:     (lambda (v bit) (turn-config-fence-stage-tool! v bit))
  close-think!:    (lambda (v) (turn-config-fence-close-think! v))
  close-turn!:     (lambda (v) (turn-config-fence-close-turn! v))
  apply-reload!:   (lambda (v th pm gt) (turn-config-fence-apply-reload! v th pm gt))
  begin-shadow!:   (lambda (v ver? jit gain?) (turn-config-fence-begin-shadow! v ver? jit gain?))
  finalize-shadow!: (lambda (v th pm gt) (turn-config-fence-finalize-shadow! v th pm gt))
  alloc-gdn-slot!: (lambda (v sl) (turn-config-fence-alloc-gdn-slot! v sl))
  release-gdn-slot!: (lambda (v sl) (turn-config-fence-release-gdn-slot! v sl))
  safe?:           (lambda (v) (turn-config-fence-safe? v))
  stats:           (lambda (v) (turn-config-fence-stats v)))

(define-poo-engine TurnQuiescentConfigEngine. (AlgorithmEngineBase. ReactiveConfigLensMixin.)
  (feature: 'turn-quiescent-config-governor)
  (implementation: 'immortal-still-turn-quiescent-config-and-shadow-evolution-fence)
  (capabilities: '(turn-quiescent-config-fence watermark-gdn-soft-limit
                   shadow-isolated-pareto-cas reactive-config-lens-causal-cone
                   still-slab-interface-backed))
  (slots:
    fence: TurnQuiescentConfigFence.
    schema: TurnConfigCellSchema.
    run-self-check:
    (lambda ()
      (let ((v (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
        (turn-config-fence-alloc-gdn-slot! v 5)
        (turn-config-fence-open-turn! v)
        (turn-config-fence-stage-tool! v 2)
        (turn-config-fence-apply-reload! v #f +TQCE-PROJ-DECISION-HEAD+ 4)
        (let ((mid-ok? (and (fx= (StillSlabIface-stride-words (cast StillSlabIface v)) +TQCE-SLAB-WORDS+)
                            (##fx= (turn-config-fence-pinned-gen v) 1)
                            (turn-config-fence-pending? v)
                            (turn-config-fence-safe? v))))
          (turn-config-fence-close-think! v)
          (turn-config-fence-close-turn! v)
          (and mid-ok?
               (##fx= (turn-config-fence-active-gen v) 2)
               (##fx= (turn-config-fence-soft-limit v) 4)
               (##fx= (turn-config-fence-draining-pinned-count v) 1)
               (turn-config-fence-release-gdn-slot! v 5)
               (##fx= (turn-config-fence-draining-pinned-count v) 0)
               (turn-config-fence-safe? v)))))))

;; Open CLOS-MOP fail-closed `contract-and` guard & 2-arg regime specialization
(.defmethod (engine-contract-admissible? (e (prototype TurnQuiescentConfigEngine.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((jit  (let ((p (assq 'host-jitter-pct ctx))) (if p (cdr p) 0)))
          (gdn  (let ((p (assq 'gdn-target ctx))) (if p (cdr p) 1)))
          (pcap (let ((p (assq 'phys-slot-cap ctx))) (if p (cdr p) +TQCE-MAX-GDN-SLOT-CAP+))))
      (and (fx>= jit 0)
           (fx<= jit +TQCE-MAX-HOST-JITTER-PCT+)
           (fx>= gdn 1)
           (fx<= gdn pcap)))))

(.defmethod (engine-specialize (e (prototype TurnQuiescentConfigEngine.))
                               (r (prototype EpistemicServingRegime.)))
  '((engine . turn-quiescent-config-governor)
    (regime . epistemic)
    (strategy . quiescent-turn-boundary-and-watermark-gdn-shrink)))
