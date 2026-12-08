;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0167: Zero-FFI Pure-Scheme Speculative Branch-Steal Lease Table
;;; (`runtime/emmu-kv/branch-steal-table.ss`).
;;;
;;; Completely replaces all 12 `c-kont-bs-*` FFI bindings and physically deletes
;;; `csrc/core/branch_steal_ops.c` & `csrc/include/kont_branch_steal.h` (zero
;;; legacy shims). Preserves the exact 64-bit packed lease word layout
;;; `[state:3 | dirty:1 | gen:16 | race_epoch:44]` and single-winner linearizable
;;; state transitions verified in `ActorBranchStealAndPrefixHandoffSafety.lean`.

(export
  +bs-state-free+ +bs-state-parked+ +bs-state-running-local+
  +bs-state-stolen-remote+ +bs-state-completed+ +bs-state-aborted+
  +bs-st-ok+ +bs-st-already-claimed+ +bs-st-stale-epoch+ +bs-st-dirty+
  +bs-st-not-found+ +bs-st-lease-expired+ +bs-st-gen-exhausted+
  bs-pack-word bs-word-state bs-word-dirty bs-word-gen bs-word-epoch
  bs-table?
  bs-table-create
  bs-table-destroy!
  bs-table-destroyed?
  bs-table-n-slots
  bs-slot-word
  bs-slot-park!
  bs-slot-mark-dirty!
  bs-slot-try-local-resume!
  bs-slot-try-steal!
  bs-slot-accept-result!
  bs-slot-cancel-race!
  bs-table-reclaim-expired!
  bs-table-stats)

;; 3-bit branch lease states packed at bits [63:61].
(def +bs-state-free+          0)
(def +bs-state-parked+        1)
(def +bs-state-running-local+ 2)
(def +bs-state-stolen-remote+ 3)
(def +bs-state-completed+     4)
(def +bs-state-aborted+       5)

;; 64-bit word bitfield constants.
(def +bs-state-shift+ 61)
(def +bs-state-mask+  #x7)
(def +bs-dirty-bit+   (arithmetic-shift 1 60))
(def +bs-gen-shift+   44)
(def +bs-gen-mask+    #xFFFF)
(def +bs-max-gen+     #xFFFF)
(def +bs-epoch-mask+  #x00000FFFFFFFFFFF)
(def +bs-u64-max+     #xFFFFFFFFFFFFFFFF)
(def +bs-max-slots+   65536)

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

(def (%bs-holds-local-qsbr-pin? w)
  (= (bs-word-state w) +bs-state-parked+))

(def (%bs-u64-exact? x)
  (and (integer? x) (exact? x) (>= x 0) (<= x +bs-u64-max+)))

(def (%bs-u32-exact? x)
  (and (integer? x) (exact? x) (>= x 0) (<= x #xFFFFFFFF)))

(defstruct bs-table
  (n-slots
   mu
   closed?
   words          ;; u64vector [n-slots]
   branch-ids     ;; u64vector [n-slots]
   park-kts       ;; u64vector [n-slots]
   deadlines      ;; u64vector [n-slots]
   min-cuts       ;; u32vector [n-slots]
   block-counts   ;; u32vector [n-slots]
   result-vals    ;; u32vector [n-slots]
   result-digests ;; u64vector [n-slots]
   roots          ;; u8vector  [n-slots * 32]
   stat-vec)      ;; u64vector [6]: pins, parked, steals_ok, steals_rej, results_ok, reclaimed
  final: #t)

(def (%with-bs-lock (t : bs-table) thunk)
  (let ((mu (bs-table-mu t)))
    (mutex-lock! mu)
    (try (thunk)
      (finally (mutex-unlock! mu)))))

(def (bs-table-create (n-slots : :fixnum))
  (if (or (fx<= n-slots 0) (fx> n-slots +bs-max-slots+))
    #f
    (make-bs-table
      n-slots
      (make-mutex 'kont-bs-table)
      #f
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

(def (bs-table-destroy! (t : bs-table)) => :void
  (when (bs-table? t)
    (%with-bs-lock t
      (lambda ()
        (bs-table-closed?-set! t #t)
        (let ((words (bs-table-words t))
              (n     (bs-table-n-slots t)))
          (let lp ((i 0))
            (when (fx< i n)
              (u64vector-set! words i 0)
              (lp (fx+ i 1))))))))
  (void))

(def (bs-table-destroyed? t) => :boolean
  (if (not (bs-table? t))
    #t
    (if (%with-bs-lock t (lambda () (bs-table-closed? t))) #t #f)))

(def (%bs-stat-inc! stats idx delta)
  (u64vector-set! stats idx (+ (u64vector-ref stats idx) delta)))

(def (%bs-stat-dec! stats idx)
  (let ((cur (u64vector-ref stats idx)))
    (when (> cur 0)
      (u64vector-set! stats idx (- cur 1)))))

(def (bs-slot-word (t : bs-table) (slot : :fixnum))
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t)))
    0
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          0
          (u64vector-ref (bs-table-words t) slot))))))

(def (bs-slot-park! (t : bs-table) (slot : :fixnum) branch-id race-epoch
                         park-kt (min-cut-pos : :fixnum) (block-count : :fixnum)
                         (root32 : :u8vector))
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-u64-exact? branch-id))
          (not (%bs-u64-exact? race-epoch))
          (not (%bs-u64-exact? park-kt))
          (not (%bs-u32-exact? min-cut-pos))
          (not (%bs-u32-exact? block-count))
          (not (u8vector? root32)) (fx< (u8vector-length root32) 32))
    (values +bs-st-not-found+ 0)
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          (values +bs-st-not-found+ 0)
          (let* ((words (bs-table-words t))
                 (cur   (u64vector-ref words slot))
                 (st    (bs-word-state cur)))
            (cond
             ((and (not (= st +bs-state-free+))
                   (not (= st +bs-state-completed+))
                   (not (= st +bs-state-aborted+)))
              (values +bs-st-already-claimed+ 0))
             (else
              (let* ((gen0 (bs-word-gen cur))
                     (gen  (if (= st +bs-state-free+) gen0 (+ gen0 1))))
                (if (and (not (= st +bs-state-free+)) (>= gen0 +bs-max-gen+))
                  (values +bs-st-gen-exhausted+ 0)
                  (let ((nxt (bs-pack-word +bs-state-parked+ 0 gen race-epoch))
                        (st6 (bs-table-stat-vec t)))
                    (u64vector-set! (bs-table-branch-ids t) slot (bitwise-and branch-id +bs-u64-max+))
                    (u64vector-set! (bs-table-park-kts t) slot (bitwise-and park-kt +bs-u64-max+))
                    (u64vector-set! (bs-table-deadlines t) slot +bs-u64-max+)
                    (u32vector-set! (bs-table-min-cuts t) slot (bitwise-and min-cut-pos #xFFFFFFFF))
                    (u32vector-set! (bs-table-block-counts t) slot (bitwise-and block-count #xFFFFFFFF))
                    (u32vector-set! (bs-table-result-vals t) slot 0)
                    (u64vector-set! (bs-table-result-digests t) slot 0)
                    (subu8vector-move! root32 0 32 (bs-table-roots t) (fx* slot 32))
                    (u64vector-set! words slot nxt)
                    (%bs-stat-inc! st6 0 1)
                    (%bs-stat-inc! st6 1 1)
                    (values +bs-st-ok+ nxt))))))))))))

(def (bs-slot-mark-dirty! (t : bs-table) (slot : :fixnum))
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t)))
    +bs-st-not-found+
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          +bs-st-not-found+
          (let* ((words (bs-table-words t))
                 (cur   (u64vector-ref words slot))
                 (st    (bs-word-state cur)))
            (cond
             ((or (= st +bs-state-free+) (= st +bs-state-completed+) (= st +bs-state-aborted+))
              +bs-st-already-claimed+)
             ((not (= (bs-word-dirty cur) 0))
              +bs-st-ok+)
             (else
              (u64vector-set! words slot (bitwise-ior cur +bs-dirty-bit+))
              +bs-st-ok+))))))))

(def (bs-slot-try-local-resume! (t : bs-table) (slot : :fixnum) cur-race-epoch)
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-u64-exact? cur-race-epoch)))
    (values +bs-st-not-found+ 0)
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          (values +bs-st-not-found+ 0)
          (let* ((words (bs-table-words t))
                 (cur   (u64vector-ref words slot))
                 (st    (bs-word-state cur))
                 (gen   (bs-word-gen cur))
                 (dirty (bs-word-dirty cur))
                 (ep    (bs-word-epoch cur))
                 (cep   (bitwise-and cur-race-epoch +bs-epoch-mask+)))
            (cond
             ((not (= st +bs-state-parked+)) (values +bs-st-already-claimed+ 0))
             ((not (= dirty 0))              (values +bs-st-dirty+ 0))
             ((< ep cep)                     (values +bs-st-stale-epoch+ 0))
             ((>= gen +bs-max-gen+)          (values +bs-st-gen-exhausted+ 0))
             (else
              (let ((nxt (bs-pack-word +bs-state-running-local+ 0 (+ gen 1) ep)))
                (u64vector-set! words slot nxt)
                (%bs-stat-dec! (bs-table-stat-vec t) 0)
                (values +bs-st-ok+ nxt))))))))))

(def (bs-slot-try-steal! (t : bs-table) (slot : :fixnum) cur-race-epoch deadline-ns)
  (let ((r32 (make-u8vector 32 0)))
    (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t))
            (not (%bs-u64-exact? cur-race-epoch))
            (not (%bs-u64-exact? deadline-ns)))
      (values +bs-st-not-found+ 0 0 0 0 0 r32)
      (%with-bs-lock t
        (lambda ()
          (if (bs-table-closed? t)
            (values +bs-st-not-found+ 0 0 0 0 0 r32)
            (let* ((words (bs-table-words t))
                   (st6   (bs-table-stat-vec t))
                   (cur   (u64vector-ref words slot))
                   (st    (bs-word-state cur))
                   (gen   (bs-word-gen cur))
                   (dirty (bs-word-dirty cur))
                   (ep    (bs-word-epoch cur))
                   (cep   (bitwise-and cur-race-epoch +bs-epoch-mask+)))
              (cond
               ((not (= st +bs-state-parked+))
                (%bs-stat-inc! st6 3 1)
                (values (if (= st +bs-state-aborted+) +bs-st-lease-expired+ +bs-st-already-claimed+)
                        0 0 0 0 0 r32))
               ((not (= dirty 0))
                (%bs-stat-inc! st6 3 1)
                (values +bs-st-dirty+ 0 0 0 0 0 r32))
               ((< ep cep)
                (%bs-stat-inc! st6 3 1)
                (values +bs-st-stale-epoch+ 0 0 0 0 0 r32))
               ((>= gen +bs-max-gen+)
                (%bs-stat-inc! st6 3 1)
                (values +bs-st-gen-exhausted+ 0 0 0 0 0 r32))
               (else
                (let ((nxt (bs-pack-word +bs-state-stolen-remote+ dirty (+ gen 1) ep))
                      (off (fx* slot 32)))
                  (u64vector-set! words slot nxt)
                  (u64vector-set! (bs-table-deadlines t) slot (bitwise-and deadline-ns +bs-u64-max+))
                  (%bs-stat-dec! st6 0)
                  (%bs-stat-inc! st6 2 1)
                  (subu8vector-move! (bs-table-roots t) off (fx+ off 32) r32 0)
                  (values +bs-st-ok+
                          nxt
                          (u64vector-ref (bs-table-branch-ids t) slot)
                          (u64vector-ref (bs-table-park-kts t) slot)
                          (u32vector-ref (bs-table-min-cuts t) slot)
                          (u32vector-ref (bs-table-block-counts t) slot)
                          r32)))))))))))

(def (bs-slot-accept-result! (t : bs-table) (slot : :fixnum) (claim-gen : :fixnum)
                                  claim-epoch cur-race-epoch
                                  (result-val : :fixnum) result-digest64)
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-u64-exact? claim-epoch))
          (not (%bs-u64-exact? cur-race-epoch))
          (not (%bs-u64-exact? result-digest64)))
    (values +bs-st-not-found+ 0)
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          (values +bs-st-not-found+ 0)
          (let* ((words (bs-table-words t))
                 (cur   (u64vector-ref words slot))
                 (st    (bs-word-state cur))
                 (gen   (bs-word-gen cur))
                 (dirty (bs-word-dirty cur))
                 (ep    (bs-word-epoch cur))
                 (clep  (bitwise-and claim-epoch +bs-epoch-mask+))
                 (cep   (bitwise-and cur-race-epoch +bs-epoch-mask+)))
            (cond
             ((= st +bs-state-aborted+)        (values +bs-st-lease-expired+ 0))
             ((not (= st +bs-state-stolen-remote+)) (values +bs-st-already-claimed+ 0))
             ((not (= gen claim-gen))          (values +bs-st-already-claimed+ 0))
             ((not (= dirty 0))                (values +bs-st-dirty+ 0))
             ((or (not (= ep clep)) (< ep cep)) (values +bs-st-stale-epoch+ 0))
             ((>= gen +bs-max-gen+)            (values +bs-st-gen-exhausted+ 0))
             (else
              (let ((nxt (bs-pack-word +bs-state-completed+ 0 (+ gen 1) ep)))
                (u64vector-set! words slot nxt)
                (u32vector-set! (bs-table-result-vals t) slot (bitwise-and result-val #xFFFFFFFF))
                (u64vector-set! (bs-table-result-digests t) slot (bitwise-and result-digest64 +bs-u64-max+))
                (%bs-stat-inc! (bs-table-stat-vec t) 4 1)
                (values +bs-st-ok+ nxt))))))))))

(def (bs-slot-cancel-race! (t : bs-table) (slot : :fixnum) fence-epoch)
  (if (or (not (bs-table? t)) (fx< slot 0) (fx>= slot (bs-table-n-slots t))
          (not (%bs-u64-exact? fence-epoch)))
    +bs-st-not-found+
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
          +bs-st-not-found+
          (let* ((words (bs-table-words t))
                 (cur   (u64vector-ref words slot))
                 (st    (bs-word-state cur))
                 (gen   (bs-word-gen cur))
                 (ep    (bs-word-epoch cur))
                 (fep   (bitwise-and fence-epoch +bs-epoch-mask+)))
            (cond
             ((and (not (= st +bs-state-parked+))
                   (not (= st +bs-state-stolen-remote+))
                   (not (= st +bs-state-running-local+)))
              +bs-st-already-claimed+)
             ((>= ep fep)           +bs-st-stale-epoch+)
             ((>= gen +bs-max-gen+) +bs-st-gen-exhausted+)
             (else
              (let ((was-pinned (%bs-holds-local-qsbr-pin? cur))
                    (nxt (bs-pack-word +bs-state-aborted+ (bs-word-dirty cur) (+ gen 1) ep)))
                (u64vector-set! words slot nxt)
                (when was-pinned
                  (%bs-stat-dec! (bs-table-stat-vec t) 0))
                +bs-st-ok+)))))))))

(def (bs-table-reclaim-expired! (t : bs-table) now-ns)
  (if (or (not (bs-table? t)) (not (%bs-u64-exact? now-ns)))
    0
    (%with-bs-lock t
      (lambda ()
        (if (bs-table-closed? t)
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
                       (st  (bs-word-state cur)))
                  (if (and (= st +bs-state-stolen-remote+)
                           (>= now-ns (u64vector-ref dls i))
                           (< (bs-word-gen cur) +bs-max-gen+))
                    (begin
                      (u64vector-set! words i
                        (bs-pack-word +bs-state-aborted+ (bs-word-dirty cur)
                                      (+ (bs-word-gen cur) 1) (bs-word-epoch cur)))
                      (lp (fx+ i 1) (fx+ cnt 1)))
                    (lp (fx+ i 1) cnt)))))))))))

(def (bs-table-stats (t : bs-table))
  (if (not (bs-table? t))
    '((local-qsbr-pins . 0) (parked-total . 0) (steals-ok . 0)
      (steals-rejected . 0) (results-ok . 0) (reclaimed-expired . 0))
    (%with-bs-lock t
      (lambda ()
        (let ((st6 (bs-table-stat-vec t)))
          `((local-qsbr-pins . ,(u64vector-ref st6 0))
            (parked-total . ,(u64vector-ref st6 1))
            (steals-ok . ,(u64vector-ref st6 2))
            (steals-rejected . ,(u64vector-ref st6 3))
            (results-ok . ,(u64vector-ref st6 4))
            (reclaimed-expired . ,(u64vector-ref st6 5))))))))
