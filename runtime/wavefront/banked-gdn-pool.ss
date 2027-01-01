;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Reusable UMA-Bounded Banked-GDN GPU Pool (`runtime/wavefront/banked-gdn-pool.ss`).
;;;
;;; Implements `BankedGdnPool.` matching `BankedGdnPoolAndSafeQuotientSafety.lean`
;;; (Theorem 50 & `[RED-NEG 48a..48c]`) and `banked_gdn_pool_and_safe_quotient_spec.qnt`:
;;;   - Eliminates per-turn Metal GDN bank alloc/free churn across consecutive `M-Cone`
;;;     and Trigger B live-fork turns (`0` GPU allocations on same-`prog`, `reqK <= capK` hit).
;;;   - Enforces free-before-grow / free-before-prog-switch so live GPU bank memory
;;;     NEVER exceeds `512 MiB` (`+banked-gdn-pool-max-uma-bytes+`, `[RED-NEG 48c]`).
;;;   - Resets `blitted-lanes := 0` on EVERY acquire and after EVERY Wave 0 execution,
;;;     forcing an unconditional prefix blit over all active lanes `0 .. K-1` before Wave 0
;;;     (`0` cross-turn recurrent state bleed, `[RED-NEG 48b]`).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP (`slot-observation` safe):
;;; ZERO C/FFI, ZERO `server/`, ZERO `Any`, ZERO top-level raw `box` globals.

(import (only-in :clan/poo/object .def object-revision)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +banked-gdn-pool-max-lanes+
  +banked-gdn-pool-max-uma-bytes+
  (struct-out banked-gdn-pool)
  BankedGdnPool.
  create-banked-gdn-pool
  banked-gdn-pool-admissible-reuse?
  banked-gdn-pool-wave-zero-admissible?
  banked-gdn-pool-acquire!
  banked-gdn-pool-mark-blitted!
  banked-gdn-pool-mark-dirty!
  banked-gdn-pool-release!
  banked-gdn-pool-stats
  gdn-pool-admissible-reuse?      gdn-pool-admissible-reuse?$clos-generic
  gdn-pool-wave-zero-admissible?  gdn-pool-wave-zero-admissible?$clos-generic)

(def +banked-gdn-pool-max-lanes+     8)
(def +banked-gdn-pool-max-uma-bytes+ 536870912) ;; 512 MiB (Lean Theorems 23 & 50)

(.def (BankedGdnPool. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:        'decode-uma-bounded-banked-gdn-pool
  implementation-name: 'free-before-grow-zero-bleed-reusable-banked-gdn-pool
  zero-ulp-exact?:     #t
  max-lanes:           +banked-gdn-pool-max-lanes+
  max-uma-bytes:       +banked-gdn-pool-max-uma-bytes+)

(.defgeneric gdn-pool-admissible-reuse? (policy pool prog req-k))
(.defgeneric gdn-pool-wave-zero-admissible? (policy pool prog req-k))

(defstruct banked-gdn-pool
  ((policy        : :t)
   (max-uma-bytes : :fixnum)
   (owner-prog    : :t)
   (bank          : :t)       ;; vector #(K p-conv p-rec cmap smap alloc-list tot-bytes) or `#f`
   (cap-k         : :fixnum)
   (active-bytes  : :fixnum)
   (blitted-lanes : :fixnum)
   (alloc-count   : :fixnum)
   (reuse-count   : :fixnum)
   (free-count    : :fixnum)
   (peak-bytes    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#banked-gdn-pool)

(def (create-banked-gdn-pool
       max-uma-bytes: (max-uma-bytes : :fixnum := +banked-gdn-pool-max-uma-bytes+)
       policy:        (policy : :t := BankedGdnPool.)) => banked-gdn-pool
  (make-banked-gdn-pool
    policy (fxmax 1 (fxmin max-uma-bytes +banked-gdn-pool-max-uma-bytes+))
    #f #f 0 0 0 0 0 0 0))

;; Pure O(1) direct path matching Lean Theorem 50 & `[RED-NEG 48a]`.
(def (%default-admissible-reuse? (p : banked-gdn-pool) prog (req-k : :fixnum)) => :boolean
  (and (not (not p.bank))
       (eq? p.owner-prog prog)
       (fx>= req-k 1)
       (fx<= req-k +banked-gdn-pool-max-lanes+)
       (fx<= req-k p.cap-k)
       (<= p.active-bytes p.max-uma-bytes)))

;; Pure O(1) direct path matching Lean `bankPoolWaveZeroAdmissible` & `[RED-NEG 48b]`.
(def (%default-wave-zero-admissible? (p : banked-gdn-pool) prog (req-k : :fixnum)) => :boolean
  (and (not (not p.bank))
       (eq? p.owner-prog prog)
       (fx>= req-k 1)
       (fx<= req-k p.cap-k)
       (fx>= p.blitted-lanes req-k)
       (<= p.active-bytes p.max-uma-bytes)))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype BankedGdnPool.)))
      (qualifier policy-append)
      '(uma-bounded-banked-gdn-reuse free-before-grow mandatory-prefix-blit-guard))

    (.defmethod (gdn-pool-admissible-reuse? (pol (prototype BankedGdnPool.)) pool prog req-k)
      (%default-admissible-reuse? (:- pool banked-gdn-pool) prog (:- req-k :fixnum)))

    (.defmethod (gdn-pool-wave-zero-admissible? (pol (prototype BankedGdnPool.)) pool prog req-k)
      (%default-wave-zero-admissible? (:- pool banked-gdn-pool) prog (:- req-k :fixnum)))))

;; Revision-checked O(1) CLOS fast-path anchors (`clos_gen_checked_monitor_preserves_zero_stale_bypass`):
;; prevents stale fast-path bypass if any runtime `.defmethod` (`:around`/`:before`/`:after`)
;; extends `gdn-pool-admissible-reuse?` or `gdn-pool-wave-zero-admissible?`.
(def %rev0-gdn-admissible-reuse
  (object-revision gdn-pool-admissible-reuse?$clos-generic))
(def %rev0-gdn-wave-zero-admissible
  (object-revision gdn-pool-wave-zero-admissible?$clos-generic))

(def (banked-gdn-pool-admissible-reuse? (pool : banked-gdn-pool) prog (req-k : :fixnum)) => :boolean
  (using (p pool :- banked-gdn-pool)
    (if (and (eq? p.policy BankedGdnPool.)
             (fx= (object-revision gdn-pool-admissible-reuse?$clos-generic)
                  %rev0-gdn-admissible-reuse))
      (%default-admissible-reuse? p prog req-k)
      (and (gdn-pool-admissible-reuse? p.policy p prog req-k) #t))))

(def (banked-gdn-pool-wave-zero-admissible? (pool : banked-gdn-pool) prog (req-k : :fixnum)) => :boolean
  (using (p pool :- banked-gdn-pool)
    (if (and (eq? p.policy BankedGdnPool.)
             (fx= (object-revision gdn-pool-wave-zero-admissible?$clos-generic)
                  %rev0-gdn-wave-zero-admissible))
      (%default-wave-zero-admissible? p prog req-k)
      (and (gdn-pool-wave-zero-admissible? p.policy p prog req-k) #t))))

;; Release any currently held GPU GDN bank cleanly (`0` leak).
(def (banked-gdn-pool-release! (pool : banked-gdn-pool) free-fn) => :void
  (using (p pool :- banked-gdn-pool)
    (when p.bank
      (let ((old-prog p.owner-prog)
            (old-bank p.bank))
        (set! p.bank #f)
        (set! p.owner-prog #f)
        (set! p.cap-k 0)
        (set! p.active-bytes 0)
        (set! p.blitted-lanes 0)
        (set! p.free-count (fx+ p.free-count 1))
        (free-fn old-prog old-bank))))
  (void))

;; Acquire a `req-k`-lane GPU GDN bank for `prog`:
;;   - Reuse hit: `0` GPU allocs/frees, resets `blitted-lanes := 0`, returns `(values bank #t)`.
;;   - Miss (cold / grow / different `prog`): frees previous bank FIRST (`[RED-NEG 48c]`),
;;     allocates `req-k` bank, enforces `tot-bytes <= max-uma-bytes`, returns `(values bank #f)`.
;;   - Rejects out-of-range `req-k` or UMA overflow fail-closed (`values #f #f`).
(def (banked-gdn-pool-acquire! (pool : banked-gdn-pool) prog (req-k : :fixnum)
                               alloc-fn free-fn)
  (using (p pool :- banked-gdn-pool)
    (cond
      ((or (fx<= req-k 0) (fx> req-k +banked-gdn-pool-max-lanes+))
       (values #f #f))
      ((banked-gdn-pool-admissible-reuse? p prog req-k)
       (set! p.blitted-lanes 0)
       (set! p.reuse-count (fx+ p.reuse-count 1))
       (values p.bank #t))
      (else
       ;; Mandatory free-before-grow / free-before-prog-switch (`Lean Theorem 50` + `[RED-NEG 48c]`)
       (banked-gdn-pool-release! p free-fn)
       (let ((nb (alloc-fn prog req-k)))
         (if (not (and (vector? nb) (fx>= (vector-length nb) 7)))
           (values #f #f)
           (let ((tot-bytes (:- (vector-ref nb 6) :fixnum)))
             (if (or (fx<= tot-bytes 0) (> tot-bytes p.max-uma-bytes))
               (begin
                 (free-fn prog nb)
                 (values #f #f))
               (begin
                 (set! p.owner-prog prog)
                 (set! p.bank nb)
                 (set! p.cap-k req-k)
                 (set! p.active-bytes tot-bytes)
                 (set! p.blitted-lanes 0)
                 (set! p.alloc-count (fx+ p.alloc-count 1))
                 (when (> tot-bytes p.peak-bytes)
                   (set! p.peak-bytes tot-bytes))
                 (values nb #f))))))))))

;; Record completion of the mandatory pre-Wave-0 prefix blit over active lanes `0 .. lanes-1`.
(def (banked-gdn-pool-mark-blitted! (pool : banked-gdn-pool) prog (lanes : :fixnum)) => :void
  (using (p pool :- banked-gdn-pool)
    (when (and p.bank (eq? p.owner-prog prog) (fx>= lanes 1) (fx<= lanes p.cap-k))
      (set! p.blitted-lanes lanes)))
  (void))

;; Mark pooled lanes dirty after Wave 0 mutates recurrent state so the next turn MUST re-blit!
(def (banked-gdn-pool-mark-dirty! (pool : banked-gdn-pool)) => :void
  (using (p pool :- banked-gdn-pool)
    (set! p.blitted-lanes 0))
  (void))

(def (banked-gdn-pool-stats (pool : banked-gdn-pool)) => :list
  (using (p pool :- banked-gdn-pool)
    `((has-bank?     . ,(and p.bank #t))
      (cap-k         . ,p.cap-k)
      (active-bytes  . ,p.active-bytes)
      (peak-bytes    . ,p.peak-bytes)
      (max-uma-bytes . ,p.max-uma-bytes)
      (blitted-lanes . ,p.blitted-lanes)
      (allocs        . ,p.alloc-count)
      (reuses        . ,p.reuse-count)
      (frees         . ,p.free-count))))
