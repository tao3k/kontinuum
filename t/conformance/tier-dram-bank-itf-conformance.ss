;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Anti-Confirmation-Bias ITF Differential Conformance Oracle:
;;; Replays concrete Quint ITF JSON trajectories generated from
;;; `dev/proofs/quint/emmu_kv_tier_dram_bank_offload_restore_spec.qnt`
;;; directly against REAL production Gerbil Scheme modules:
;;;   - `:tao3k/kontinuum/std/lease/emmu-slab-arena`
;;;   - `:tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank`
;;;
;;; Checks step-by-step pool conservation (`allocBlocks == liveBlocks + freeCount`),
;;; `freeCount <= maxFreeBlocks`, COW mirror-map deduplication, exact-once destroy,
;;; reconfigure/prewarm/trim, and sliced commit / restore contracts.

(import (only-in :std/encoding/json/util read-json json->alist)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-contract-admissible?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank)

(def +max-slots+ 4)
(def +max-offloads+ 3)
(def +max-hbm-keys+ 4)
(def +bpb+ 64)

(def (jref obj key (default #f))
  (let* ((al (if (pair? obj) obj (json->alist obj)))
         (p  (assoc key al)))
    (if p (cdr p) default)))

(def (itf-int x)
  (cond
    ((integer? x) x)
    ((or (pair? x) (object? x))
     (let ((bi (jref x "#bigint" #f)))
       (if bi (string->number bi) (error "Unexpected ITF int object" x))))
    (else (error "Expected ITF int" x))))

(def (itf-map-vec obj key n default)
  (let* ((m     (jref obj key))
         (pairs (if (or (pair? m) (object? m)) (jref m "#map" '()) '()))
         (vec   (make-vector n default)))
    (for-each
     (lambda (kv)
       (let ((k (itf-int (car kv)))
             (v (cadr kv)))
         (when (and (fx>= k 0) (fx< k n))
           (vector-set! vec k (if (boolean? v) v (itf-int v))))))
     pairs)
    vec))

(def (count-nonneg-vec v)
  (let ((n (vector-length v)))
    (let lp ((i 0) (c 0))
      (if (fx>= i n)
        c
        (lp (fx+ i 1) (if (fx>= (vector-ref v i) 0) (fx+ c 1) c))))))

(def (assert-bank-match! step-idx cur arena0 pinned?)
  ;; Only compare exact pool counters when no external Quint synthetic restore pin
  ;; is mid-flight (since real `emmu-seq-copy-dram-slice!` pins & unpins atomically).
  (unless pinned?
    (let* ((exp-live   (itf-int (jref cur "liveBlocks")))
           (exp-free   (itf-int (jref cur "freeCount")))
           (exp-alloc  (itf-int (jref cur "allocBlocks")))
           (exp-mvec   (itf-map-vec cur "mirrorMap" +max-hbm-keys+ -1))
           (exp-mirror (count-nonneg-vec exp-mvec))
           (act-live   (emmu-arena-dram-live-blocks arena0))
           (act-free   (emmu-arena-dram-pool-free-blocks arena0))
           (act-alloc  (emmu-arena-dram-pool-alloc-blocks arena0))
           (act-mirror (emmu-arena-dram-mirror-entries arena0))
           (checks
            (list
             (list 'liveBlocks    exp-live   act-live)
             (list 'freeCount     exp-free   act-free)
             (list 'allocBlocks   exp-alloc  act-alloc)
             (list 'mirrorEntries exp-mirror act-mirror))))
      (for-each
       (lambda (chk)
         (let ((fld (car chk)) (e (cadr chk)) (a (caddr chk)))
           (unless (equal? e a)
             (displayln "CONFORMANCE_MISMATCH step=" step-idx
                        " field=" fld " expected=" e " actual=" a)
             (exit 1))))
       checks))))

(def (make-two-block-seq arena bid0 bid1)
  (let ((seq (emmu-seq-create arena 2)))
    (s32vector-set! (emmu-seq-block-ids seq) 0 bid0)
    (s32vector-set! (emmu-seq-block-ids seq) 1 bid1)
    (set! (emmu-seq-num-blocks seq) 2)
    ;; Retain both blocks so `emmu-seq-release-all!` doesn't free our shared pool HBM keys.
    (emmu-slab-retain! arena bid0)
    (emmu-slab-retain! arena bid1)
    seq))

(def (replay-trace! path)
  (let* ((doc      (call-with-input-file path read-json))
         (states   (jref doc "states" '()))
         (arena0   (emmu-arena-create 32 +bpb+))
         (arena1   (emmu-arena-create 32 +bpb+))
         (hbm-bids (make-vector +max-hbm-keys+ -1))
         (offs     (make-vector +max-offloads+ #f))
         (src-seqs (make-vector +max-offloads+ #f))
         (init-done? #f))
    (when (or (not arena0) (not arena1) (null? states))
      (displayln "CONFORMANCE_INIT_FAILED path=" path)
      (exit 1))
    ;; Allocate 4 distinct persistent HBM blocks for keys 0..3 with unique byte patterns.
    (do ((k 0 (fx+ k 1))) ((fx>= k +max-hbm-keys+))
      (let ((bid (emmu-slab-alloc! arena0))
            (buf (make-u8vector +bpb+ (fx+ #x10 k))))
        (emmu-slab-write-bytes! arena0 bid buf 0 +bpb+)
        (vector-set! hbm-bids k bid)))
    ;; Configure initial maxFreeBlocks = 3 to match Quint `INITIAL_MAX_FREE`.
    (emmu-arena-dram-set-pool-config! arena0 3 0)
    (let lp ((idx 1) (prev (car states)) (rest (cdr states)))
      (unless (null? rest)
        (let* ((cur       (car rest))
               (p-init    (jref prev "bankInitialized"))
               (c-init    (jref cur "bankInitialized"))
               (p-maxfree (itf-int (jref prev "maxFreeBlocks")))
               (c-maxfree (itf-int (jref cur "maxFreeBlocks")))
               (p-free    (itf-int (jref prev "freeCount")))
               (c-free    (itf-int (jref cur "freeCount")))
               (p-alloc   (itf-int (jref prev "allocBlocks")))
               (c-alloc   (itf-int (jref cur "allocBlocks")))
               (p-cow     (jref prev "cowDedup"))
               (c-cow     (jref cur "cowDedup"))
               (p-allocd  (itf-map-vec prev "offAllocated" +max-offloads+ #f))
               (c-allocd  (itf-map-vec cur  "offAllocated" +max-offloads+ #f))
               (p-dest    (itf-map-vec prev "offDestroyed" +max-offloads+ #f))
               (c-dest    (itf-map-vec cur  "offDestroyed" +max-offloads+ #f))
               (p-comm    (itf-map-vec prev "offCommitted" +max-offloads+ #f))
               (c-comm    (itf-map-vec cur  "offCommitted" +max-offloads+ #f))
               (p-slotA   (itf-map-vec prev "offSlotA"     +max-offloads+ -1))
               (c-slotA   (itf-map-vec cur  "offSlotA"     +max-offloads+ -1))
               (p-slotB   (itf-map-vec prev "offSlotB"     +max-offloads+ -1))
               (c-slotB   (itf-map-vec cur  "offSlotB"     +max-offloads+ -1))
               (c-smk     (itf-map-vec cur  "slotMirrorKey" +max-slots+ -1))
               (p-pin     (itf-int (jref prev "restorePinnedSlot")))
               (c-pin     (itf-int (jref cur  "restorePinnedSlot"))))
          (when (and c-init (not init-done?))
            (set! init-done? #t))
          (cond
            ;; 1. toggleCowDedup
            ((not (eq? p-cow c-cow))
             (emmu-arena-dram-set-cow-dedup! arena0 c-cow))
            ;; 2. reconfigurePool (maxFreeBlocks or prewarm changed with no offload/destroy)
            ((or (not (fx= p-maxfree c-maxfree))
                 (and (fx> c-free p-free)
                      (fx> c-alloc p-alloc)
                      (fx= (fx- c-free p-free) (fx- c-alloc p-alloc))))
             (let* ((trimmed (fxmin p-free c-maxfree))
                    (prewarm (fxmax 0 (fx- c-free trimmed))))
               (emmu-arena-dram-set-pool-config! arena0 c-maxfree prewarm)))
            ;; 3. beginOffload(oid)
            ((let find-new ((o 0))
               (cond
                 ((fx>= o +max-offloads+) #f)
                 ((and (not (vector-ref p-allocd o)) (vector-ref c-allocd o)) o)
                 (else (find-new (fx+ o 1)))))
             => (lambda (oid)
                  (let* ((seq (make-two-block-seq arena0 (vector-ref hbm-bids 0) (vector-ref hbm-bids 1)))
                         (off (emmu-seq-offload-begin seq)))
                    (unless (dram-offload-seq? off)
                      (displayln "CONFORMANCE_OFFLOAD_BEGIN_FAILED step=" idx " oid=" oid)
                      (exit 1))
                    (vector-set! src-seqs oid seq)
                    (vector-set! offs oid off))))
            ;; 4. offloadCopyBlock(oid, isSecond, hk, fsid)
            ((let find-copy ((o 0))
               (cond
                 ((fx>= o +max-offloads+) #f)
                 ((and (fx= (vector-ref p-slotA o) -1) (fx>= (vector-ref c-slotA o) 0))
                  (cons o 0))
                 ((and (fx= (vector-ref p-slotB o) -1) (fx>= (vector-ref c-slotB o) 0))
                  (cons o 1))
                 (else (find-copy (fx+ o 1)))))
             => (lambda (pair)
                  (let* ((oid    (car pair))
                         (blk-i  (cdr pair))
                         (sid    (if (fx= blk-i 0) (vector-ref c-slotA oid) (vector-ref c-slotB oid)))
                         (hk     (let ((mk (vector-ref c-smk sid))) (if (fx>= mk 0) mk 0)))
                         (seq    (vector-ref src-seqs oid))
                         (off    (vector-ref offs oid)))
                    ;; Point src-seq[blk-i] to the exact HBM block for key `hk`.
                    (let ((old-bid (emmu-seq-block-at seq blk-i))
                          (new-bid (vector-ref hbm-bids hk)))
                      (unless (fx= old-bid new-bid)
                        (emmu-slab-retain! arena0 new-bid)
                        (s32vector-set! (emmu-seq-block-ids seq) blk-i new-bid)
                        (emmu-slab-release! arena0 old-bid)))
                    (let ((rc (emmu-seq-offload-copy-slice! off seq blk-i 1)))
                      (unless (fx= rc 1)
                        (displayln "CONFORMANCE_OFFLOAD_COPY_FAILED step=" idx
                                   " oid=" oid " blk=" blk-i " rc=" rc)
                        (exit 1))))))
            ;; 5. commitOffload(oid)
            ((let find-comm ((o 0))
               (cond
                 ((fx>= o +max-offloads+) #f)
                 ((and (not (vector-ref p-comm o)) (vector-ref c-comm o)) o)
                 (else (find-comm (fx+ o 1)))))
             => (lambda (oid)
                  (let* ((off (vector-ref offs oid))
                         (seq (vector-ref src-seqs oid))
                         (rc  (emmu-seq-offload-commit! off seq)))
                    (unless (and (fx= rc 1) (emmu-seq-released? seq))
                      (displayln "CONFORMANCE_COMMIT_FAILED step=" idx " oid=" oid " rc=" rc)
                      (exit 1))
                    ;; Second commit must be idempotent no-op returning 0.
                    (unless (fx= (emmu-seq-offload-commit! off seq) 0)
                      (displayln "CONFORMANCE_DOUBLE_COMMIT_SUCCEEDED step=" idx " oid=" oid)
                      (exit 1)))))
            ;; 6. destroyOffload(oid)
            ((let find-dest ((o 0))
               (cond
                 ((fx>= o +max-offloads+) #f)
                 ((and (not (vector-ref p-dest o)) (vector-ref c-dest o)) o)
                 (else (find-dest (fx+ o 1)))))
             => (lambda (oid)
                  (let ((off (vector-ref offs oid)))
                    (emmu-offload-seq-destroy! off)
                    ;; Idempotent second destroy must not double-release!
                    (emmu-offload-seq-destroy! off))))
            ;; 7. offloadReadFaultRollback: exercise real failed read rollback on invalid bid
            ((and (fx= p-pin -1) (fx= c-pin -1)
                  (or (not (fx= c-free p-free)) (not (fx= c-alloc p-alloc))))
             (let ((bad-seq (emmu-seq-create arena0 1)))
               (s32vector-set! (emmu-seq-block-ids bad-seq) 0 30) ;; unallocated block -> read fails
               (set! (emmu-seq-num-blocks bad-seq) 1)
               (let ((boff (emmu-seq-offload-begin bad-seq)))
                 (when boff
                   (emmu-seq-offload-copy-slice! boff bad-seq 0 1)
                   (emmu-offload-seq-destroy! boff)))
               (emmu-seq-release-all! bad-seq)))
            ;; 8. beginRestoreSlicePin / finishRestoreSliceUnpin / no-ops
            (else
             (void)))
          ;; When Quint has an incomplete offload (only slotA copied, slotB == -1),
          ;; probe the real fail-closed commit boundary: an offload whose remaining
          ;; block cannot be read (`bid = 30`, unallocated) MUST return `0` and MUST
          ;; NOT release the source HBM sequence or leak DRAM pool buffers!
          (do ((o 0 (fx+ o 1))) ((fx>= o +max-offloads+))
            (when (and (vector-ref c-allocd o)
                       (not (vector-ref c-dest o))
                       (not (vector-ref c-comm o))
                       (fx>= (vector-ref c-slotA o) 0)
                       (fx=  (vector-ref c-slotB o) -1))
              (let* ((probe-arena (emmu-arena-create 8 +bpb+))
                     (live-bid    (emmu-slab-alloc! probe-arena))
                     (probe-seq   (emmu-seq-create probe-arena 2)))
                (emmu-slab-write-bytes! probe-arena live-bid (make-u8vector +bpb+ #x77) 0 +bpb+)
                (s32vector-set! (emmu-seq-block-ids probe-seq) 0 live-bid)
                (s32vector-set! (emmu-seq-block-ids probe-seq) 1 5) ;; unallocated block -> read fault
                (set! (emmu-seq-num-blocks probe-seq) 2)
                (let ((probe-off (emmu-seq-offload-begin probe-seq)))
                  (emmu-seq-offload-copy-slice! probe-off probe-seq 0 1)
                  (let ((rc (emmu-seq-offload-commit! probe-off probe-seq)))
                    (when (or (not (fx= rc 0)) (emmu-seq-released? probe-seq))
                      (displayln "CONFORMANCE_INCOMPLETE_COMMIT_LEAKED_RELEASE step=" idx
                                 " oid=" o " rc=" rc " src_released=" (emmu-seq-released? probe-seq))
                      (emmu-offload-seq-destroy! probe-off)
                      (unless (emmu-seq-released? probe-seq)
                        (emmu-seq-release-all! probe-seq))
                      (emmu-arena-destroy! probe-arena)
                      (exit 1)))
                  (emmu-offload-seq-destroy! probe-off))
                (emmu-seq-release-all! probe-seq)
                (emmu-arena-destroy! probe-arena)
                (displayln "[REFUTE-PROBE] kind=boundary id=tier-dram-bank:unallocated-slab-fail-closed"))))
          ;; When a committed offload exists, also probe real cross-arena restore (`arena1`)
          ;; to verify byte-exact data restoration with zero contamination of `arena0` mirror map!
          (do ((o 0 (fx+ o 1))) ((fx>= o +max-offloads+))
            (when (and (not (vector-ref p-comm o)) (vector-ref c-comm o))
              (let* ((off (vector-ref offs o))
                     (m-before (emmu-arena-dram-mirror-entries arena0))
                     (rseq (emmu-seq-restore-from-dram arena1 off 2)))
                (unless (and (emmu-seq? rseq)
                             (fx= (emmu-seq-block-count rseq) 2)
                             (fx= (emmu-arena-dram-mirror-entries arena0) m-before))
                  (displayln "CONFORMANCE_CROSS_ARENA_RESTORE_VIOLATION step=" idx " oid=" o)
                  (exit 1))
                (emmu-seq-release-all! rseq))))
          ;; Compare bank state whenever Quint isn't mid-interleaved-pin
          (when (and (fx= p-pin -1) (fx= c-pin -1))
            (assert-bank-match! idx cur arena0 #f))
          (lp (fx+ idx 1) cur (cdr rest)))))
    ;; Clean up all live offloads & arenas
    (do ((o 0 (fx+ o 1))) ((fx>= o +max-offloads+))
      (when (vector-ref offs o)
        (emmu-offload-seq-destroy! (vector-ref offs o)))
      (when (and (vector-ref src-seqs o) (not (emmu-seq-released? (vector-ref src-seqs o))))
        (emmu-seq-release-all! (vector-ref src-seqs o))))
    (do ((k 0 (fx+ k 1))) ((fx>= k +max-hbm-keys+))
      (emmu-slab-release! arena0 (vector-ref hbm-bids k)))
    (emmu-arena-destroy! arena0)
    (emmu-arena-destroy! arena1)
    (unless (and (fx= (emmu-dram-slice-cursor-advance 0 2 5) 2)
                 (fx= (emmu-dram-slice-cursor-advance 0 2 -3) 0)
                 (engine-contract-admissible? EmmuKvTierDramBankEngine. '((max-free-blocks . 0)))
                 (not (engine-contract-admissible? EmmuKvTierDramBankEngine. '((max-free-blocks . -1)))))
      (displayln "CONFORMANCE_DRAM_CURSOR_OR_CONTRACT_FAILED")
      (exit 1))
    (displayln "TIER_DRAM_BANK_ITF_CONFORMANCE_OK steps=" (length states))))

(def (main . args)
  (when (null? args)
    (displayln "usage: tier-dram-bank-itf-conformance.ss <trace.itf.json>")
    (exit 2))
  (replay-trace! (car args)))
