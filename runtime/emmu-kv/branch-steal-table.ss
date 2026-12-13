;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/branch-steal-table`
;;; File: `runtime/emmu-kv/branch-steal-table.ss`
;;;
;;; Feature Scope — Zero-FFI Pure-Scheme Speculative Branch-Steal Lease Table:
;;;   1. Exact 64-bit packed lease word layout
;;;      `[state:3 | dirty:1 | gen:16 | race_epoch:44]` with single-winner
;;;      linearizable transitions between local resume and remote steal.
;;;   2. Two-step generation headroom budget (`+bs-park-max-gen+ = 65533`,
;;;      `+bs-claim-max-gen+ = 65534`, `+bs-max-gen+ = 65535`): guarantees
;;;      every active slot (`PARKED`, `RUNNING_LOCAL`, `STOLEN_REMOTE`) can
;;;      always reach a terminal state (`COMPLETED` or `ABORTED`) with zero
;;;      generation-ceiling deadlock and zero permanent QSBR pin leaks.
;;;   3. Exact four-domain QSBR pin conservation (`local-qsbr-pins == count(PARKED)`)
;;;      and exact-once atomic `closed-b` destroy scrubbing all lease words,
;;;      payload arrays, 32-byte Merkle roots, and `local-qsbr-pins` to zero,
;;;      with wait-free `O(1)` `bs-table-destroyed?`.
;;;   4. Exact 44-bit unsigned epoch, 16-bit unsigned generation, and 32-bit
;;;      unsigned result firewalls (fail-closed `+bs-st-not-found+`, zero
;;;      silent modular wraparound).
;;;   5. Symmetric local completion (`bs-slot-complete-local!`), lock-consistent
;;;      result inspection (`bs-slot-result`), zero-closure `unwind-protect`
;;;      `with-bs-lock` locking, Zero-`Any`, Zero-FFI, and tracked CLOS-MOP
;;;      prototype `BranchStealTableEngine.` inheriting `[AlgorithmEngineBase.]`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +bs-state-free+ +bs-state-parked+ +bs-state-running-local+
  +bs-state-stolen-remote+ +bs-state-completed+ +bs-state-aborted+
  +bs-st-ok+ +bs-st-already-claimed+ +bs-st-stale-epoch+ +bs-st-dirty+
  +bs-st-not-found+ +bs-st-lease-expired+ +bs-st-gen-exhausted+
  +bs-park-max-gen+ +bs-claim-max-gen+ +bs-max-epoch+
  bs-pack-word bs-word-state bs-word-dirty bs-word-gen bs-word-epoch
  bs-table?
  bs-table-create
  bs-table-destroy!
  bs-table-destroyed?
  bs-table-n-slots
  bs-slot-word
  bs-slot-result
  bs-slot-park!
  bs-slot-mark-dirty!
  bs-slot-try-local-resume!
  bs-slot-try-steal!
  bs-slot-accept-result!
  bs-slot-complete-local!
  bs-slot-cancel-race!
  bs-table-reclaim-expired!
  bs-table-stats
  BranchStealTableEngine.)

;; 3-bit branch lease states packed at bits [63:61].
(def +bs-state-free+          0)
(def +bs-state-parked+        1)
(def +bs-state-running-local+ 2)
(def +bs-state-stolen-remote+ 3)
(def +bs-state-completed+     4)
(def +bs-state-aborted+       5)

;; 64-bit word bitfield constants and two-step generation headroom bounds.
(def +bs-state-shift+   61)
(def +bs-state-mask+    #x7)
(def +bs-dirty-bit+     (arithmetic-shift 1 60))
(def +bs-gen-shift+     44)
(def +bs-gen-mask+      #xFFFF)
(def +bs-max-gen+       #xFFFF)
(def +bs-claim-max-gen+ #xFFFE)
(def +bs-park-max-gen+  #xFFFD)
(def +bs-epoch-mask+    #x00000FFFFFFFFFFF)
(def +bs-max-epoch+     #x00000FFFFFFFFFFF)
(def +bs-u64-max+       #xFFFFFFFFFFFFFFFF)
(def +bs-u32-max+       #xFFFFFFFF)
(def +bs-max-slots+     65536)

;; Transition status codes.
(def +bs-st-ok+              0)
(def +bs-st-already-claimed+ 1)
(def +bs-st-stale-epoch+     2)
(def +bs-st-dirty+           3)
(def +bs-st-not-found+       4)
(def +bs-st-lease-expired+   5)
(def +bs-st-gen-exhausted+   6)

(def (bs-pack-word state dirty gen race-epoch)
  (bitwise-ior
    (arithmetic-shift (bitwise-and state +bs-state-mask+) +bs-state-shift+)
    (if (not (= dirty 0)) +bs-dirty-bit+ 0)
    (arithmetic-shift (bitwise-and gen +bs-gen-mask+) +bs-gen-shift+)
    (bitwise-and race-epoch +bs-epoch-mask+)))

(def (bs-word-state w) (extract-bit-field 3 61 w))
(def (bs-word-dirty w) (extract-bit-field 1 60 w))
(def (bs-word-gen w)   (extract-bit-field 16 44 w))
(def (bs-word-epoch w) (extract-bit-field 44 0 w))

(def (%bs-holds-local-qsbr-pin? w) => :boolean
  (fx= (:- (bs-word-state w) :fixnum) +bs-state-parked+))

(def (%bs-u64-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +bs-u64-max+)))

(def (%bs-epoch-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +bs-max-epoch+)))

(def (%bs-u32-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +bs-u32-max+)))

(def (%bs-gen-exact? x) => :boolean
  (and (fixnum? x) (fx>= x 0) (fx<= x +bs-max-gen+)))

(defstruct bs-table
  ((n-slots        : :fixnum)
   (mu             : :t)
   (closed-b       : :t)
   (words          : :u64vector)
   (branch-ids     : :u64vector)
   (park-kts       : :u64vector)
   (deadlines      : :u64vector)
   (min-cuts       : :u32vector)
   (block-counts   : :u32vector)
   (result-vals    : :u32vector)
   (result-digests : :u64vector)
   (roots          : :u8vector)
   (stat-vec       : :u64vector)) ;; [6]: pins, parked, steals_ok, steals_rej, results_ok, reclaimed
  final: #t)

;; Zero-closure exception-safe mutex acquisition macro.
(defrules with-bs-lock ()
  ((_ t body ...)
   (with-completion-fifo-gate (bs-table-mu t) body ...)))

(def (%bs-closed-fast? (t : bs-table)) => :boolean
  (not (fx= (atomic-fxbox-ref (bs-table-closed-b t) (memory-order acquire)) 0)))

(def (%bs-stat-inc! (stats : :u64vector) (idx : :fixnum) (delta : :fixnum)) => :void
  (u64vector-set! stats idx (+ (u64vector-ref stats idx) delta)))

(def (%bs-stat-dec! (stats : :u64vector) (idx : :fixnum)) => :void
  (let ((cur (u64vector-ref stats idx)))
    (when (> cur 0)
      (u64vector-set! stats idx (- cur 1)))))

(def (bs-table-create (n-slots : :fixnum))
  (if (or (not (fixnum? n-slots)) (fx<= n-slots 0) (fx> n-slots +bs-max-slots+))
    #f
    (make-bs-table
      n-slots
      (make-completion-fifo-gate 'kont-bs-table)
      (make-atomic-fxbox 0)
      (make-u64vector n-slots 0)
      (make-u64vector n-slots 0)
      (make-u64vector n-slots 0)
      (make-u64vector n-slots +bs-u64-max+)
      (make-u32vector n-slots 0)
      (make-u32vector n-slots 0)
      (make-u32vector n-slots 0)
      (make-u64vector n-slots 0)
      (make-u8vector (fx* n-slots 32) 0)
      (make-u64vector 6 0))))

(def (bs-table-destroy! t) => :void
  (when (and (bs-table? t)
             (fx= (atomic-fxbox-swap! (bs-table-closed-b t) 1 (memory-order acquire-release)) 0))
    (with-bs-lock t
      (let ((words    (bs-table-words t))
            (bids     (bs-table-branch-ids t))
            (pkts     (bs-table-park-kts t))
            (dls      (bs-table-deadlines t))
            (mcuts    (bs-table-min-cuts t))
            (bcs      (bs-table-block-counts t))
            (rvals    (bs-table-result-vals t))
            (rdigs    (bs-table-result-digests t))
            (roots    (bs-table-roots t))
            (n        (bs-table-n-slots t)))
        (u64vector-set! (bs-table-stat-vec t) 0 0)
        (let lp ((i 0))
          (when (fx< i n)
            (u64vector-set! words i 0)
            (u64vector-set! bids i 0)
            (u64vector-set! pkts i 0)
            (u64vector-set! dls i +bs-u64-max+)
            (u32vector-set! mcuts i 0)
            (u32vector-set! bcs i 0)
            (u32vector-set! rvals i 0)
            (u64vector-set! rdigs i 0)
            (lp (fx+ i 1))))
        (let ((rlen (u8vector-length roots)))
          (let rlp ((j 0))
            (when (fx< j rlen)
              (u8vector-set! roots j 0)
              (rlp (fx+ j 1))))))))
  (void))

;; Wait-free O(1) atomic acquire closed check.
(def (bs-table-destroyed? t) => :boolean
  (if (not (bs-table? t))
    #t
    (%bs-closed-fast? t)))

(def (bs-slot-word t (slot : :fixnum))
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (%bs-closed-fast? t))
    0
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        0
        (u64vector-ref (bs-table-words t) slot)))))

(def (bs-slot-result t (slot : :fixnum))
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (%bs-closed-fast? t))
    (values +bs-state-free+ 0 0)
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        (values +bs-state-free+ 0 0)
        (let* ((w  (u64vector-ref (bs-table-words t) slot))
               (st (:- (bs-word-state w) :fixnum)))
          (if (fx= st +bs-state-completed+)
            (values st
                    (u32vector-ref (bs-table-result-vals t) slot)
                    (u64vector-ref (bs-table-result-digests t) slot))
            (values st 0 0)))))))

(def (bs-slot-park! t (slot : :fixnum) branch-id race-epoch
                    park-kt (min-cut-pos : :fixnum) (block-count : :fixnum)
                    (root32 : :u8vector))
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-u64-exact? branch-id))
          (not (%bs-epoch-exact? race-epoch))
          (not (%bs-u64-exact? park-kt))
          (not (%bs-u32-exact? min-cut-pos))
          (not (%bs-u32-exact? block-count))
          (not (u8vector? root32)) (fx< (u8vector-length root32) 32)
          (%bs-closed-fast? t))
    (values +bs-st-not-found+ 0)
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        (values +bs-st-not-found+ 0)
        (let* ((words (bs-table-words t))
               (cur   (u64vector-ref words slot))
               (st    (:- (bs-word-state cur) :fixnum)))
          (if (and (not (fx= st +bs-state-free+))
                   (not (fx= st +bs-state-completed+))
                   (not (fx= st +bs-state-aborted+)))
            (values +bs-st-already-claimed+ 0)
            (let* ((gen0 (:- (bs-word-gen cur) :fixnum))
                   (gen  (if (fx= st +bs-state-free+) gen0 (fx+ gen0 1))))
              (if (fx> gen +bs-park-max-gen+)
                (values +bs-st-gen-exhausted+ 0)
                (let ((nxt (bs-pack-word +bs-state-parked+ 0 gen race-epoch))
                      (st6 (bs-table-stat-vec t)))
                  (u64vector-set! (bs-table-branch-ids t) slot branch-id)
                  (u64vector-set! (bs-table-park-kts t) slot park-kt)
                  (u64vector-set! (bs-table-deadlines t) slot +bs-u64-max+)
                  (u32vector-set! (bs-table-min-cuts t) slot min-cut-pos)
                  (u32vector-set! (bs-table-block-counts t) slot block-count)
                  (u32vector-set! (bs-table-result-vals t) slot 0)
                  (u64vector-set! (bs-table-result-digests t) slot 0)
                  (subu8vector-move! root32 0 32 (bs-table-roots t) (fx* slot 32))
                  (u64vector-set! words slot nxt)
                  (%bs-stat-inc! st6 0 1)
                  (%bs-stat-inc! st6 1 1)
                  (values +bs-st-ok+ nxt))))))))))

(def (bs-slot-mark-dirty! t (slot : :fixnum))
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (%bs-closed-fast? t))
    +bs-st-not-found+
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        +bs-st-not-found+
        (let* ((words (bs-table-words t))
               (cur   (u64vector-ref words slot))
               (st    (:- (bs-word-state cur) :fixnum)))
          (cond
           ((or (fx= st +bs-state-free+)
                (fx= st +bs-state-completed+)
                (fx= st +bs-state-aborted+))
            +bs-st-already-claimed+)
           ((not (fx= (:- (bs-word-dirty cur) :fixnum) 0))
            +bs-st-ok+)
           (else
            (u64vector-set! words slot (bitwise-ior cur +bs-dirty-bit+))
            +bs-st-ok+)))))))

(def (bs-slot-try-local-resume! t (slot : :fixnum) cur-race-epoch)
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-epoch-exact? cur-race-epoch))
          (%bs-closed-fast? t))
    (values +bs-st-not-found+ 0)
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        (values +bs-st-not-found+ 0)
        (let* ((words (bs-table-words t))
               (cur   (u64vector-ref words slot))
               (st    (:- (bs-word-state cur) :fixnum))
               (gen   (:- (bs-word-gen cur) :fixnum))
               (dirty (:- (bs-word-dirty cur) :fixnum))
               (ep    (bs-word-epoch cur)))
          (cond
           ((not (fx= st +bs-state-parked+)) (values +bs-st-already-claimed+ 0))
           ((not (fx= dirty 0))              (values +bs-st-dirty+ 0))
           ((< ep cur-race-epoch)            (values +bs-st-stale-epoch+ 0))
           ((fx> gen +bs-park-max-gen+)      (values +bs-st-gen-exhausted+ 0))
           (else
            (let ((nxt (bs-pack-word +bs-state-running-local+ 0 (fx+ gen 1) ep)))
              (u64vector-set! words slot nxt)
              (%bs-stat-dec! (bs-table-stat-vec t) 0)
              (values +bs-st-ok+ nxt)))))))))

(def (bs-slot-try-steal! t (slot : :fixnum) cur-race-epoch deadline-ns)
  (let ((r32 (make-u8vector 32 0)))
    (if (or (not (bs-table? t)) (not (fixnum? slot))
            (fx< slot 0) (fx>= slot (bs-table-n-slots t))
            (not (%bs-epoch-exact? cur-race-epoch))
            (not (%bs-u64-exact? deadline-ns))
            (%bs-closed-fast? t))
      (values +bs-st-not-found+ 0 0 0 0 0 r32)
      (with-bs-lock t
        (if (%bs-closed-fast? t)
          (values +bs-st-not-found+ 0 0 0 0 0 r32)
          (let* ((words (bs-table-words t))
                 (st6   (bs-table-stat-vec t))
                 (cur   (u64vector-ref words slot))
                 (st    (:- (bs-word-state cur) :fixnum))
                 (gen   (:- (bs-word-gen cur) :fixnum))
                 (dirty (:- (bs-word-dirty cur) :fixnum))
                 (ep    (bs-word-epoch cur)))
            (cond
             ((not (fx= st +bs-state-parked+))
              (%bs-stat-inc! st6 3 1)
              (values (if (fx= st +bs-state-aborted+)
                        +bs-st-lease-expired+
                        +bs-st-already-claimed+)
                      0 0 0 0 0 r32))
             ((not (fx= dirty 0))
              (%bs-stat-inc! st6 3 1)
              (values +bs-st-dirty+ 0 0 0 0 0 r32))
             ((< ep cur-race-epoch)
              (%bs-stat-inc! st6 3 1)
              (values +bs-st-stale-epoch+ 0 0 0 0 0 r32))
             ((fx> gen +bs-park-max-gen+)
              (%bs-stat-inc! st6 3 1)
              (values +bs-st-gen-exhausted+ 0 0 0 0 0 r32))
             (else
              (let ((nxt (bs-pack-word +bs-state-stolen-remote+ 0 (fx+ gen 1) ep))
                    (off (fx* slot 32)))
                (u64vector-set! words slot nxt)
                (u64vector-set! (bs-table-deadlines t) slot deadline-ns)
                (%bs-stat-dec! st6 0)
                (%bs-stat-inc! st6 2 1)
                (subu8vector-move! (bs-table-roots t) off (fx+ off 32) r32 0)
                (values +bs-st-ok+
                        nxt
                        (u64vector-ref (bs-table-branch-ids t) slot)
                        (u64vector-ref (bs-table-park-kts t) slot)
                        (u32vector-ref (bs-table-min-cuts t) slot)
                        (u32vector-ref (bs-table-block-counts t) slot)
                        r32))))))))))

(def (%bs-commit-terminal-result! t (slot : :fixnum) (expected-state : :fixnum)
                                  (claim-gen : :fixnum) claim-epoch cur-race-epoch
                                  (result-val : :fixnum) result-digest64)
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-gen-exact? claim-gen))
          (not (%bs-epoch-exact? claim-epoch))
          (not (%bs-epoch-exact? cur-race-epoch))
          (not (%bs-u32-exact? result-val))
          (not (%bs-u64-exact? result-digest64))
          (%bs-closed-fast? t))
    (values +bs-st-not-found+ 0)
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        (values +bs-st-not-found+ 0)
        (let* ((words (bs-table-words t))
               (cur   (u64vector-ref words slot))
               (st    (:- (bs-word-state cur) :fixnum))
               (gen   (:- (bs-word-gen cur) :fixnum))
               (dirty (:- (bs-word-dirty cur) :fixnum))
               (ep    (bs-word-epoch cur)))
          (cond
           ((fx= st +bs-state-aborted+)      (values +bs-st-lease-expired+ 0))
           ((not (fx= st expected-state))    (values +bs-st-already-claimed+ 0))
           ((not (fx= gen claim-gen))        (values +bs-st-already-claimed+ 0))
           ((not (fx= dirty 0))              (values +bs-st-dirty+ 0))
           ((or (not (= ep claim-epoch)) (< ep cur-race-epoch))
            (values +bs-st-stale-epoch+ 0))
           ((fx> gen +bs-claim-max-gen+)     (values +bs-st-gen-exhausted+ 0))
           (else
            (let ((nxt (bs-pack-word +bs-state-completed+ 0 (fx+ gen 1) ep)))
              (u64vector-set! words slot nxt)
              (u32vector-set! (bs-table-result-vals t) slot result-val)
              (u64vector-set! (bs-table-result-digests t) slot result-digest64)
              (%bs-stat-inc! (bs-table-stat-vec t) 4 1)
              (values +bs-st-ok+ nxt)))))))))

(def (bs-slot-accept-result! t (slot : :fixnum) (claim-gen : :fixnum)
                             claim-epoch cur-race-epoch
                             (result-val : :fixnum) result-digest64)
  (%bs-commit-terminal-result! t slot +bs-state-stolen-remote+
                               claim-gen claim-epoch cur-race-epoch
                               result-val result-digest64))

(def (bs-slot-complete-local! t (slot : :fixnum) (claim-gen : :fixnum)
                              claim-epoch cur-race-epoch
                              (result-val : :fixnum) result-digest64)
  (%bs-commit-terminal-result! t slot +bs-state-running-local+
                               claim-gen claim-epoch cur-race-epoch
                               result-val result-digest64))

(def (bs-slot-cancel-race! t (slot : :fixnum) fence-epoch)
  (if (or (not (bs-table? t)) (not (fixnum? slot))
          (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-epoch-exact? fence-epoch))
          (%bs-closed-fast? t))
    +bs-st-not-found+
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        +bs-st-not-found+
        (let* ((words (bs-table-words t))
               (cur   (u64vector-ref words slot))
               (st    (:- (bs-word-state cur) :fixnum))
               (gen   (:- (bs-word-gen cur) :fixnum))
               (ep    (bs-word-epoch cur)))
          (cond
           ((and (not (fx= st +bs-state-parked+))
                 (not (fx= st +bs-state-stolen-remote+))
                 (not (fx= st +bs-state-running-local+)))
            +bs-st-already-claimed+)
           ((>= ep fence-epoch)         +bs-st-stale-epoch+)
           ((fx> gen +bs-claim-max-gen+) +bs-st-gen-exhausted+)
           (else
            (let ((was-pinned (%bs-holds-local-qsbr-pin? cur))
                  (nxt (bs-pack-word +bs-state-aborted+ (bs-word-dirty cur)
                                     (fx+ gen 1) ep)))
              (u64vector-set! words slot nxt)
              (when was-pinned
                (%bs-stat-dec! (bs-table-stat-vec t) 0))
              +bs-st-ok+))))))))

(def (bs-table-reclaim-expired! t now-ns)
  (if (or (not (bs-table? t))
          (not (%bs-u64-exact? now-ns))
          (%bs-closed-fast? t))
    0
    (with-bs-lock t
      (if (%bs-closed-fast? t)
        0
        (let ((words (bs-table-words t))
              (dls   (bs-table-deadlines t))
              (n     (bs-table-n-slots t)))
          (let lp ((i 0) (cnt 0))
            (if (fx>= i n)
              (begin
                (when (fx> cnt 0)
                  (%bs-stat-inc! (bs-table-stat-vec t) 5 cnt))
                cnt)
              (let* ((cur (u64vector-ref words i))
                     (st  (:- (bs-word-state cur) :fixnum))
                     (gen (:- (bs-word-gen cur) :fixnum)))
                (if (and (fx= st +bs-state-stolen-remote+)
                         (>= now-ns (u64vector-ref dls i))
                         (fx<= gen +bs-claim-max-gen+))
                  (begin
                    (u64vector-set! words i
                      (bs-pack-word +bs-state-aborted+ (bs-word-dirty cur)
                                    (fx+ gen 1) (bs-word-epoch cur)))
                    (lp (fx+ i 1) (fx+ cnt 1)))
                  (lp (fx+ i 1) cnt))))))))))

(def (bs-table-stats t)
  (if (not (bs-table? t))
    '((local-qsbr-pins . 0) (parked-total . 0) (steals-ok . 0)
      (steals-rejected . 0) (results-ok . 0) (reclaimed-expired . 0))
    (with-bs-lock t
      (let ((st6 (bs-table-stat-vec t)))
        `((local-qsbr-pins . ,(u64vector-ref st6 0))
          (parked-total . ,(u64vector-ref st6 1))
          (steals-ok . ,(u64vector-ref st6 2))
          (steals-rejected . ,(u64vector-ref st6 3))
          (results-ok . ,(u64vector-ref st6 4))
          (reclaimed-expired . ,(u64vector-ref st6 5)))))))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (BranchStealTableEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-branch-steal-table
  implementation-name: 'pure-scheme-speculative-branch-steal-lease-table
  zero-ffi?: #t
  zero-ulp-exact?: #t
  park-max-gen: +bs-park-max-gen+
  claim-max-gen: +bs-claim-max-gen+
  max-epoch: +bs-max-epoch+)

(def (%bs-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype BranchStealTableEngine.)) ctx)
  (qualifier contract-and)
  (let ((slots (%bs-ctx-get ctx 'n-slots 256))
        (epoch (%bs-ctx-get ctx 'race-epoch 0))
        (open? (%bs-ctx-get ctx 'table-open? #t))
        (headroom? (%bs-ctx-get ctx 'enforce-gen-headroom? #t)))
    (and (fixnum? slots) (fx>= slots 1) (fx<= slots +bs-max-slots+)
         (%bs-epoch-exact? epoch)
         (boolean? open?) open?
         (boolean? headroom?) headroom?)))

(defmethod/tracked (engine-capabilities (eng (prototype BranchStealTableEngine.)))
  (qualifier policy-append)
  '(two-step-generation-headroom-liveness
    four-domain-qsbr-pin-conservation
    exact-epoch-gen-and-result-firewalls
    symmetric-local-and-remote-completion
    exact-once-atomic-destroy-scrub
    zero-closure-unwind-protect-locking))

(defmethod/tracked (engine-specialize (eng (prototype BranchStealTableEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . single-winner-speculative-branch-steal)
    (enforce-gen-headroom? . #t)
    (detach-qsbr-pin-on-claim? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype BranchStealTableEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . single-winner-speculative-branch-steal)
    (enforce-gen-headroom? . #t)
    (detach-qsbr-pin-on-claim? . #t)))
