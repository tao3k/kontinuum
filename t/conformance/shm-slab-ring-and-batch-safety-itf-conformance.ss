;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/shm_slab_ring_and_batch_safety_spec.qnt` and Lean
;;; `BackwardSearch` attack trace
;;; `dev/proofs/attacks/shm-slab-ring-and-batch-safety-attack.json`
;;; directly to REAL production module `std/lease/shm-slab-engine.ss`.

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/lease/shm-slab-engine)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

;; Pure-Scheme thread-safe in-memory mmap backend implementing the exact 5-op
;; `shm-mmap-ops` protocol for real `shm-slab-engine.ss` execution under SMP.
(def (make-mem-shm-backend)
  (let ((gate  (make-completion-fifo-gate 'shm-mem-backend))
        (buf   #f)
        (words (make-hash-table))
        (base  #x10000000))
    (make-shm-mmap-ops
      ;; open-fn: (path total-bytes create-flag out-u64) -> 1 | 0
      (lambda (_path tot create-flag out)
        (with-completion-fifo-gate gate
          (if (fx= create-flag 1)
            (begin
              (set! buf (make-u8vector tot 0))
              (set! words (make-hash-table))
              (u64vector-set! out 0 base)
              (u64vector-set! out 1 tot)
              1)
            (if buf
              (begin
                (u64vector-set! out 0 base)
                (u64vector-set! out 1 (u8vector-length buf))
                1)
              0))))
      ;; close-fn: (base total-bytes path unlink-flag) -> void
      (lambda (_base _tot _path unlink-flag)
        (with-completion-fifo-gate gate
          (when (fx= unlink-flag 1)
            (set! buf #f)
            (set! words (make-hash-table)))
          (void)))
      ;; atomic-fn: (base off op expected desired) -> u64
      (lambda (_base off op expected desired)
        (with-completion-fifo-gate gate
          (let ((cur (or (hash-get words off) 0)))
            (cond
              ((fx= op 0) cur)
              ((fx= op 1) (hash-put! words off desired) desired)
              ((fx= op 2)
               (when (= cur expected)
                 (hash-put! words off desired))
               cur)
              ((fx= op 3)
               (hash-put! words off (+ cur desired))
               cur)
              (else 0)))))
      ;; copy-u8-fn: (base off vec vec-off len dir) -> 1 | 0
      (lambda (_base off vec vec-off len dir)
        (with-completion-fifo-gate gate
          (if (or (not buf) (< off 0) (> (+ off len) (u8vector-length buf)))
            0
            (begin
              (if (fx= dir 0)
                (subu8vector-move! vec vec-off (+ vec-off len) buf off)
                (subu8vector-move! buf off (+ off len) vec vec-off))
              1))))
      ;; memcpy-fn: (dst-addr src-addr len) -> len
      (lambda (dst-addr src-addr len)
        (with-completion-fifo-gate gate
          (if (not buf)
            0
            (let ((doff (- dst-addr base))
                  (soff (- src-addr base)))
              (when (and (>= doff 0) (>= soff 0)
                         (<= (+ doff len) (u8vector-length buf))
                         (<= (+ soff len) (u8vector-length buf)))
                (let ((tmp (subu8vector buf soff (+ soff len))))
                  (subu8vector-move! tmp 0 len buf doff)))
              len)))))))

(def (word-state w) (bitwise-and (arithmetic-shift w -62) 3))
(def (word-pins w)  (bitwise-and (arithmetic-shift w -48) 16383))
(def (word-epoch w) (bitwise-and w #x0000FFFFFFFFFFFF))

(def (replay-backward-attack-trace! root)
  (let* ((ops (make-mem-shm-backend))
         (h   (shm-engine-open! ops "/mem/attack" 7 2 64 #t))
         (steps (jlist (jref root "steps"))))
    (assert-true! 'attack-open (shm-ring-handle? h))
    (let-values (((sl ep) (shm-engine-acquire-write! h)))
      (let* ((payload (u8vector 11 22 33 44 55 66 77 88))
             (dig     (shm-engine-write-seal! h sl ep payload 8 1 0 #t)))
        (assert-true! 'attack-sealed (integer? dig))
        (assert-true! 'attack-pinned (shm-engine-try-pin! h sl ep))
        (for-each
          (lambda (step)
            (let* ((st       (jref step "state"))
                   (c-clob   (jint (jref st "staleClobbers")))
                   (c-uaf    (jint (jref st "uafRecycles")))
                   ;; Attempt stale seal-raw on a LIVE SEALED+PINNED slot:
                   ;; hardened `%seal-slot!` must fail BEFORE mutating metadata!
                   (stale-ok (shm-engine-seal-raw! h sl ep 4 99 99 #f))
                   (uaf-ok   (shm-engine-try-recycle! h sl))
                   (dst      (make-u8vector 8 0))
                   (rlen     (shm-engine-read-copy! h sl ep dst 8))
                   (vok?     (shm-engine-verify-digest64? h sl ep dig #t))
                   (clobber  (if (or stale-ok (not (fx= rlen 8)) (not vok?)) 1 0))
                   (uaf      (if uaf-ok 1 0)))
              (assert-eq! 'attack-zero-stale-clobber clobber c-clob)
              (assert-eq! 'attack-zero-uaf-recycle uaf c-uaf)))
          steps)
        (assert-true! 'attack-unpin (shm-engine-unpin! h sl +shm-unpin-recycle+))))
    (shm-engine-close! h #t)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let* ((ops    (make-mem-shm-backend))
             (h      (shm-engine-open! ops "/mem/itf" 3 1 64 #t))
             (cur-ep 1)
             (states (jlist (jref root "states"))))
        (assert-true! 'itf-open (shm-ring-handle? h))
        (for-each
          (lambda (st)
            (let ((act   (jstr st "lastAction"))
                  (q-st  (jint (jref st "slotState")))
                  (q-pn  (jint (jref st "slotPins")))
                  (q-ep  (jint (jref st "slotEpoch")))
                  (q-pub (jint (jref st "publishedCount")))
                  (q-rec (jint (jref st "recycledCount")))
                  (q-clb (jint (jref st "staleClobbers")))
                  (q-uaf (jint (jref st "uafRecycles"))))
              (cond
                ((string=? act "init") (void))
                ((string=? act "acquire-write")
                 (let-values (((sl ep) (shm-engine-acquire-write! h)))
                   (assert-eq! 'itf-acq-slot sl 0)
                   (set! cur-ep ep)))
                ((string=? act "abort-write")
                 (assert-true! 'itf-abort (shm-engine-abort-write! h 0 cur-ep)))
                ((string=? act "seal-write")
                 (let ((dig (shm-engine-fill-seal! h 0 cur-ep 42 16 1 0 #t)))
                   (assert-true! 'itf-seal (integer? dig))))
                ((string=? act "try-pin")
                 (assert-true! 'itf-pin (shm-engine-try-pin! h 0 cur-ep)))
                ((string=? act "unpin-only")
                 (assert-true! 'itf-unpin-only (shm-engine-unpin! h 0 +shm-unpin-only+)))
                ((string=? act "unpin-retire")
                 (assert-true! 'itf-unpin-retire (shm-engine-unpin! h 0 +shm-unpin-retire+)))
                ((string=? act "try-recycle")
                 (assert-true! 'itf-recycle (shm-engine-try-recycle! h 0))))
              (let* ((w   (shm-engine-slot-word h 0))
                     (sts (shm-engine-stats h)))
                (assert-eq! 'itf-state (word-state w) q-st)
                (assert-eq! 'itf-pins (word-pins w) q-pn)
                (assert-eq! 'itf-epoch (word-epoch w) q-ep)
                (assert-eq! 'itf-published (cdr (assq 'published sts)) q-pub)
                (assert-eq! 'itf-recycled (cdr (assq 'recycled sts)) q-rec)
                (assert-eq! 'itf-zero-stale-clobber 0 q-clb)
                (assert-eq! 'itf-zero-uaf 0 q-uaf))))
          states)
        (shm-engine-close! h #t)))))

(def (probe-boundary-shm-ring-and-batch!)
  (let ((ops (make-mem-shm-backend)))
    ;; Fail-closed open bounds
    (assert-false! 'open-neg-region (shm-engine-open! ops "/m" -1 4 64 #t))
    (assert-false! 'open-zero-slots (shm-engine-open! ops "/m" 1 0 64 #t))
    (assert-false! 'open-huge-slots (shm-engine-open! ops "/m" 1 65537 64 #t))
    (assert-false! 'open-zero-bytes (shm-engine-open! ops "/m" 1 4 0 #t))
    (assert-false! 'open-huge-bytes (shm-engine-open! ops "/m" 1 4 16777217 #t))
    (assert-false! 'open-missing-attach (shm-engine-open! ops "/m" 1 4 64 #f))

    (let ((h (shm-engine-open! ops "/mem/b" 9 4 64 #t)))
      (assert-true! 'open-ok (shm-ring-handle? h))
      (assert-eq! 'region-id (shm-engine-region-id h) 9)
      (assert-eq! 'n-slots (shm-engine-n-slots h) 4)
      (assert-eq! 'slot-bytes (shm-engine-slot-bytes h) 64)
      ;; Page alignment and OOB guards
      (assert-eq! 'page-align-off (modulo (shm-engine-slot-file-offset h 0) 4096) 0)
      (assert-eq! 'slot-stride (- (shm-engine-slot-file-offset h 1)
                                  (shm-engine-slot-file-offset h 0)) 64)
      (assert-eq! 'oob-off-neg (shm-engine-slot-file-offset h -1) 0)
      (assert-eq! 'oob-off-hi (shm-engine-slot-file-offset h 4) 0)
      (assert-eq! 'oob-ptr-hi (shm-engine-slot-ptr-addr h 4) 0)
      (assert-true! 'ptr-addr-pos (> (shm-engine-slot-ptr-addr h 0) 0))
      (assert-eq! 'oob-word (shm-engine-slot-word h -1) 0)

      ;; Attach secondary reader handle
      (let ((h2 (shm-engine-open! ops "/mem/b" 0 0 0 #f)))
        (assert-true! 'attach-ok (shm-ring-handle? h2))
        (assert-eq! 'attach-region (shm-engine-region-id h2) 9)
        (assert-eq! 'attach-slots (shm-engine-n-slots h2) 4)

        ;; Write-seal + digest verify + stale-epoch seal-raw non-clobber + invalid unpin mode
        (let-values (((sl ep) (shm-engine-acquire-write! h)))
          (let* ((src (u8vector 1 2 3 4 5 6 7 8 9 10))
                 (dig (shm-engine-write-seal! h sl ep src 10 2 5 #t)))
            (assert-true! 'write-seal-dig (integer? dig))
            (assert-false! 'write-seal-oob-len (shm-engine-write-seal! h sl ep src 65 2 5 #t))
            (assert-false! 'write-seal-wrong-ep (shm-engine-write-seal! h sl (+ ep 1) src 10 2 5 #t))
            (assert-false! 'pin-wrong-ep (shm-engine-try-pin! h2 sl (+ ep 1)))
            (assert-true! 'pin-ok (shm-engine-try-pin! h2 sl ep))
            ;; Stale seal-raw must fail without clobbering metadata
            (assert-false! 'stale-seal-raw-rejected (shm-engine-seal-raw! h sl ep 2 9 9 #f))
            ;; Copy-to-addr and read-copy
            (let ((dst (make-u8vector 10 0)))
              (assert-eq! 'read-copy-len (shm-engine-read-copy! h2 sl ep dst 10) 10)
              (assert-eq! 'read-copy-exact dst src)
              (assert-eq! 'read-copy-too-small (shm-engine-read-copy! h2 sl ep dst 5) -1)
              (assert-true! 'verify-dig-ok (shm-engine-verify-digest64? h2 sl ep dig #t))
              (assert-false! 'verify-dig-bad (shm-engine-verify-digest64? h2 sl ep (+ dig 1) #t))
              (assert-true! 'verify-no-0ulp (shm-engine-verify-digest64? h2 sl ep 0 #f)))
            ;; Invalid unpin modes must fail closed without altering pin count
            (assert-false! 'unpin-mode-neg (shm-engine-unpin! h2 sl -1))
            (assert-false! 'unpin-mode-hi (shm-engine-unpin! h2 sl 3))
            (assert-eq! 'pins-preserved-after-bad-mode (word-pins (shm-engine-slot-word h2 sl)) 1)
            (assert-false! 'recycle-while-pinned (shm-engine-try-recycle! h sl))
            ;; Unpin-retire + reclaim-unpinned!
            (assert-true! 'unpin-retire (shm-engine-unpin! h2 sl +shm-unpin-retire+))
            (assert-eq! 'reclaim-one (shm-engine-reclaim-unpinned! h) 1)
            (assert-eq! 'epoch-bumped (word-epoch (shm-engine-slot-word h sl)) (+ ep 1))))

        ;; Copy-from-addr-seal + copy-to-addr
        (let-values (((sl0 ep0) (shm-engine-acquire-write! h)))
          (let* ((src-addr (shm-engine-slot-ptr-addr h (fxremainder (fx+ sl0 1) 4)))
                 (dig (shm-engine-copy-from-addr-seal! h sl0 ep0 src-addr 16 1 0 #t)))
            (assert-true! 'copy-from-addr-ok (integer? dig))
            (assert-true! 'pin-copy (shm-engine-try-pin! h sl0 ep0))
            (assert-eq! 'copy-to-addr-len
                        (shm-engine-copy-to-addr! h sl0 ep0 src-addr 16) 16)
            (assert-eq! 'copy-to-addr-null
                        (shm-engine-copy-to-addr! h sl0 ep0 0 16) -1)
            (assert-true! 'unpin-rec (shm-engine-unpin! h sl0 +shm-unpin-recycle+))))

        ;; Batch fill + consume + invalid unpin-mode fail-closed + batch overflow rollback
        (let ((entries (make-u64vector 16 0)))
          (assert-false! 'batch-overflow-rollback (shm-engine-fill-batch! h 5 1 16 1 0 #t entries))
          ;; After rollback all 4 slots must remain FREE
          (assert-true! 'batch-fill-4 (shm-engine-fill-batch! h 4 7 16 1 0 #t entries))
          (assert-eq! 'consume-bad-mode-0 (shm-engine-consume-batch! h 4 entries #t 99) 0)
          (assert-eq! 'consume-all-4 (shm-engine-consume-batch! h 4 entries #t +shm-unpin-recycle+) 4)
          ;; Raw batch seal + consume
          (assert-true! 'seal-raw-batch-2 (shm-engine-seal-raw-batch! h 2 16 1 0 #t entries))
          (assert-eq! 'consume-raw-2 (shm-engine-consume-batch! h 2 entries #t +shm-unpin-recycle+) 2))

        ;; Close handle is idempotent and fail-closed afterwards
        (shm-engine-close! h2 #f)
        (shm-engine-close! h #t)
        (shm-engine-close! h #t)
        (assert-false! 'closed-pin (shm-engine-try-pin! h 0 1))
        (assert-eq! 'closed-reclaim (shm-engine-reclaim-unpinned! h) 0)
        (assert-eq! 'closed-stats-pub (cdr (assq 'published (shm-engine-stats h))) 0)))))

(def (probe-concurrency-8thread-shm-ring-storm!)
  (let* ((ops   (make-mem-shm-backend))
         (h     (shm-engine-open! ops "/mem/storm" 5 16 32 #t))
         (errs  (make-atomic-fxbox 0))
         (done  (make-atomic-fxbox 0))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 25)
                            (let-values (((sl ep) (shm-engine-acquire-write! h)))
                              (when sl
                                (let ((dig (shm-engine-fill-seal! h sl ep (fx+ tid k) 16 tid k #t)))
                                  (if (not (integer? dig))
                                    (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))
                                    (begin
                                      (if (shm-engine-try-pin! h sl ep)
                                        (begin
                                          (unless (shm-engine-verify-digest64? h sl ep dig #t)
                                            (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                          ;; Pinned slot must NEVER be recyclable
                                          (when (shm-engine-try-recycle! h sl)
                                            (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                          (unless (shm-engine-unpin! h sl +shm-unpin-recycle+)
                                            (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                          (atomic-fxbox-fetch-add! done 1 (memory-order acquire-release)))
                                        (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (let ((sts (shm-engine-stats h)))
      (assert-eq! 'storm-shm-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)
      (assert-eq! 'storm-shm-all-completed (atomic-fxbox-ref done (memory-order acquire)) 200)
      (assert-eq! 'storm-shm-zero-leaked-pins (cdr (assq 'total-pins sts)) 0)
      (assert-eq! 'storm-shm-pub-eq-rec (cdr (assq 'published sts)) (cdr (assq 'recycled sts))))
    (shm-engine-close! h #t)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi shm-slab-ring-and-batch-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-shm-ring-and-batch!)
  (emit-refute-probe! "boundary" "shm-slab-ring-and-batch-safety:slot-word-metadata-clobber-and-batch-bounds")
  (probe-concurrency-8thread-shm-ring-storm!)
  (emit-refute-probe! "concurrency" "shm-slab-ring-and-batch-safety:concurrent-8thread-pin-seal-recycle-storm"))
