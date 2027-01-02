;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0167: Zero-FFI Pure-Scheme Container Bounds, Prefix-Block FNV-1a Hashing,
;;; COW Lineage Cluster Planner, PLAS/FIFO Step Scheduler, Signed FWHT Rotation,
;;; Castagnoli CRC32C, Atomic Epoch Ledger, and Static Wave Capability Constants
;;; (`runtime/emmu-kv/container-lineage-ops.ss`).
;;;
;;; Uses native Gerbil Standard Library (`:std/vector/u8vector`,
;;; `subf32vector-move!`) and Tier-1 `HostOsTelemetryCap.`/`HostProcessCap.`
;;; with ZERO C FFI and ZERO legacy wrappers.

(import (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability czw-cap-mask e2e-cap-mask tpr-cap-mask erw-cap-mask)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/vector/u8vector
        (only-in :std/encoding/json string->json current-json-read-options make-JSONReadOptions)
(only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-prefix-blocks-s32!)
        (only-in :tao3k/kontinuum/std/algorithms/content-packstore crc32c-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/substrate-capability
                 make-substrate-plas-capability
                 register-substrate-plas-capability!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-kind host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  ;; Container bounds & security validators (replaces 8 c-kont-st-*/gguf-*/container-check-* FFI)
  st-hdr-bounds-valid
  st-shard-filename-safe
  gguf-align-up-checked
  container-check-st-header
  container-check-st-shard-name
  container-check-gguf-align
  container-check-fp8-block-size
  container-check-mxfp4-pair
  ;; Prefix block FNV-1a hashes, COW lineage cluster planner, PLAS scheduler, signed FWHT (11 FFI)
  prefix-block-hashes-s32!
  prefix-block-hashes-s32-slice!
  lineage-build-plan-flat!
  plas-step-arrays!
  plas-create
  plas-destroy!
  plas-submit!
  plas-step!
  plas-last-picked-at
  plas-bench-vs-fifo-x100
  fwht-f32!
  ;; Castagnoli CRC32C (1 FFI)
  crc32c-u8vector
  ;; Atomic monotonic epoch ledger (2 FFI)
  epoch-ledger-read
  epoch-ledger-persist!
  ;; Static per-wave capability bitmasks (replaces 7 c-kont-*-caps FFI)
  vpt-megawave-cap-mask
  czw-cap-mask
  e2e-cap-mask
  tpr-cap-mask
  erw-cap-mask
  cgw-cap-mask
  gss-cap-mask container-lineage-ops-fault-count reset-container-lineage-ops-fault-count!)

(def *container-lineage-ops-fault-count* (make-atomic-fxbox 0))
(def (container-lineage-ops-fault-count) => :fixnum (atomic-fxbox-ref *container-lineage-ops-fault-count* (memory-order acquire)))
(def (reset-container-lineage-ops-fault-count!) => :void (atomic-fxbox-set! *container-lineage-ops-fault-count* 0 (memory-order release)) (void))
(def (%container-lineage-ops-record-fault! _e) (atomic-fxbox-fetch-add! *container-lineage-ops-fault-count* 1 (memory-order relaxed)) (void))
(def (%container-lineage-ops-record-fault-zero! _e) => :fixnum (atomic-fxbox-fetch-add! *container-lineage-ops-fault-count* 1 (memory-order relaxed)) 0) (def (%container-lineage-ops-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *container-lineage-ops-fault-count* 1 (memory-order relaxed)) #f) (def (%container-lineage-ops-record-fault-neg1! _e) => :fixnum (atomic-fxbox-fetch-add! *container-lineage-ops-fault-count* 1 (memory-order relaxed)) -1)

(def +u32-max+            #xFFFFFFFF)
(def +u64-max+            #xFFFFFFFFFFFFFFFF)
(def +i64-max+            #x7FFFFFFFFFFFFFFF)
(def +st-max-header-bytes+ (* 64 1024 1024))
(def +fp8-max-block-dim+  65536)
(def +lineage-max-b+      256)
(def +lineage-max-groups+ 64)
(def +lineage-min-shared+ 4)

;; ---------------------------------------------------------------------------
;; 1. Fail-Closed Container Bounds & Security Validators (8 FFI -> pure Scheme)
;; ---------------------------------------------------------------------------

(def (st-hdr-bounds-valid file-size hdr-len max-hdr)
  (if (or (< file-size 16) (= hdr-len 0) (> hdr-len max-hdr) (> hdr-len (- file-size 8)))
    0
    1))

(def (container-check-st-header hdr-len file-size)
  (if (> file-size +u64-max+)
    0
    (st-hdr-bounds-valid file-size hdr-len +st-max-header-bytes+)))

(def (st-shard-filename-safe fname)
  (if (or (not (string? fname)) (= (string-length fname) 0))
    0
    (let ((n (string-length fname)))
      (if (or (char=? (string-ref fname 0) #\.) (>= n 250))
        0
        (let lp ((i 0))
          (if (fx>= i n)
            1
            (let* ((ch (string-ref fname i))
                   (c  (char->integer ch)))
              (cond
               ((or (fx< c #x20) (fx= c #x7F) (char=? ch #\/) (char=? ch #\\)) 0)
               ((and (char=? ch #\.) (fx< (fx+ i 1) n) (char=? (string-ref fname (fx+ i 1)) #\.)) 0)
               (else (lp (fx+ i 1)))))))))))

(def (container-check-st-shard-name fname)
  (st-shard-filename-safe fname))

(def (gguf-align-up-checked pos alignment file-size)
  (if (or (<= alignment 0) (> alignment 4096)
          (not (= (bitwise-and alignment (- alignment 1)) 0)))
    -1
    (let ((rem (- alignment 1)))
      (if (> pos (- +u64-max+ rem))
        -1
        (let ((aligned (bitwise-and (+ pos rem) (bitwise-not rem))))
          (if (or (> aligned file-size) (> aligned +i64-max+))
            -1
            aligned))))))

(def (container-check-gguf-align pos alignment file-size out-u64)
  (if (or (not (u64vector? out-u64)) (fx< (u64vector-length out-u64) 1)
          (> pos +u64-max+) (> file-size +u64-max+) (> pos file-size)
          (< alignment 1) (> alignment 4096)
          (not (= (bitwise-and alignment (- alignment 1)) 0)))
    0
    (let* ((rem (bitwise-and pos (- alignment 1)))
           (pad (if (= rem 0) 0 (- alignment rem))))
      (if (> pad (- file-size pos))
        0
        (begin
          (u64vector-set! out-u64 0 (+ pos pad))
          1)))))

(def %fp8-json-opts (make-JSONReadOptions object-as-hash: #t))

(def (%json-find-wbs obj)
  (if (hash-table? obj)
    (let ((v (or (hash-ref obj "weight_block_size" #f)
                 (hash-ref obj 'weight_block_size #f))))
      (if v
        v
        (let lp ((vals (hash-values obj)))
          (if (null? vals)
            #f
            (or (%json-find-wbs (car vals)) (lp (cdr vals)))))))
    #f))

(def (container-check-fp8-block-size cfg-json out-u32-2)
  (when (and (u32vector? out-u32-2) (fx>= (u32vector-length out-u32-2) 2))
    (u32vector-set! out-u32-2 0 0)
    (u32vector-set! out-u32-2 1 0))
  (if (or (not (string? cfg-json)) (not (u32vector? out-u32-2)) (fx< (u32vector-length out-u32-2) 2))
    0
    (with-catch
      %container-lineage-ops-record-fault-zero!
      (lambda ()
        (let* ((obj (parameterize ((current-json-read-options %fp8-json-opts))
                      (string->json cfg-json)))
               (wbs (%json-find-wbs obj))
               (ls  (cond ((list? wbs) wbs)
                          ((vector? wbs) (vector->list wbs))
                          (else #f))))
          (if (and ls (= (length ls) 2))
            (let ((br (car ls))
                  (bc (cadr ls)))
              (if (and (integer? br) (exact? br) (>= br 1) (<= br +fp8-max-block-dim+)
                       (integer? bc) (exact? bc) (>= bc 1) (<= bc +fp8-max-block-dim+))
                (begin
                  (u32vector-set! out-u32-2 0 br)
                  (u32vector-set! out-u32-2 1 bc)
                  1)
                0))
            0))))))

(def (%st-validate-tensor-span? off-start off-end data-size count elem-bytes)
  (and (> elem-bytes 0)
       (<= off-start off-end)
       (<= off-end data-size)
       (<= count (quotient +u64-max+ elem-bytes))
       (= (- off-end off-start) (* count elem-bytes))))

(def (container-check-mxfp4-pair b0 b1 b-size s0 s1 s-size rows cols)
  (if (or (> b0 +u64-max+) (> b1 +u64-max+) (> b-size +u64-max+)
          (> s0 +u64-max+) (> s1 +u64-max+) (> s-size +u64-max+)
          (= rows 0) (= cols 0) (not (= (bitwise-and cols 31) 0)))
    0
    (if (and (%st-validate-tensor-span? b0 b1 b-size rows (arithmetic-shift cols -1))
             (%st-validate-tensor-span? s0 s1 s-size rows (arithmetic-shift cols -5)))
      1
      0)))

;; ---------------------------------------------------------------------------
;; 2. Prefix Block FNV-1a Hashing (1 FFI -> pure Scheme)
;; ---------------------------------------------------------------------------

(def (prefix-block-hashes-s32-slice! (toks-s32 : :s32vector) (tok-off : :fixnum)
                                          (n-toks : :fixnum) (tpb : :fixnum) scope-salt
                                          (out-u64 : :u64vector) (out-off : :fixnum))
  (if (or (fx<= tpb 0) (fx< tok-off 0) (fx< n-toks 0)
          (fx> (fx+ tok-off n-toks) (s32vector-length toks-s32))
          (fx< out-off 0))
    -1
    (let ((n-blks (fxquotient n-toks tpb)))
      (if (fx> (fx+ out-off n-blks) (u64vector-length out-u64))
        -1
        (fnv64-prefix-blocks-s32! toks-s32 tok-off n-toks tpb scope-salt out-u64 out-off n-blks)))))

(def (prefix-block-hashes-s32! (toks-s32 : :s32vector) (n-toks : :fixnum)
                                    (tpb : :fixnum) scope-salt
                                    (out-u64 : :u64vector) (out-off : :fixnum))
  (prefix-block-hashes-s32-slice! toks-s32 0 n-toks tpb scope-salt out-u64 out-off))

;; ---------------------------------------------------------------------------
;; 3. COW Prefix-Lineage Cluster Planner (1 FFI -> pure Scheme)
;; ---------------------------------------------------------------------------

(def (%lc-row-full-blocks (positions : :u32vector) (b : :fixnum) (max-blks : :fixnum) (tpb : :fixnum))
  (if (fx<= tpb 0)
    0
    (let ((pos (u32vector-ref positions b)))
      (if (= pos +u32-max+)
        max-blks
        (let ((full (quotient (+ pos 1) tpb)))
          (if (> full max-blks) max-blks full))))))

(def (%lc-lcp-phys (pt : :s32vector) (pos : :u32vector) (a : :fixnum) (b : :fixnum)
                   (max-blks : :fixnum) (tpb : :fixnum))
  (let* ((fa  (%lc-row-full-blocks pos a max-blks tpb))
         (fb  (%lc-row-full-blocks pos b max-blks tpb))
         (lim (fxmin fa fb))
         (oa  (fx* a max-blks))
         (ob  (fx* b max-blks)))
    (let lp ((k 0))
      (if (and (fx< k lim)
               (let ((va (s32vector-ref pt (fx+ oa k))))
                 (and (fx>= va 0) (fx= va (s32vector-ref pt (fx+ ob k))))))
        (lp (fx+ k 1))
        k))))

(def (%lc-cmp-rows (pt : :s32vector) (pos : :u32vector) (a : :fixnum) (b : :fixnum)
                   (max-blks : :fixnum) (tpb : :fixnum))
  (let* ((fa  (%lc-row-full-blocks pos a max-blks tpb))
         (fb  (%lc-row-full-blocks pos b max-blks tpb))
         (lim (fxmin fa fb))
         (oa  (fx* a max-blks))
         (ob  (fx* b max-blks)))
    (let lp ((k 0))
      (if (fx>= k lim)
        (cond
         ((not (fx= fa fb)) (if (fx> fa fb) -1 1))
         ((fx< a b) -1)
         ((fx> a b) 1)
         (else 0))
        (let ((va (s32vector-ref pt (fx+ oa k)))
              (vb (s32vector-ref pt (fx+ ob k))))
          (if (not (fx= va vb))
            (if (fx< va vb) -1 1)
            (lp (fx+ k 1))))))))

(def (lineage-build-plan-flat! (pt-s32 : :s32vector) (pos-u32 : :u32vector)
                                    (B : :fixnum) (max-blks : :fixnum) (tpb : :fixnum)
                                    (out-rows-u32 : :u32vector) (out-sh-u32 : :u32vector)
                                    (meta-u64 : :u64vector))
  (when (and (u64vector? meta-u64) (fx>= (u64vector-length meta-u64) 3))
    (u64vector-set! meta-u64 0 0)
    (u64vector-set! meta-u64 1 0)
    (u64vector-set! meta-u64 2 0))
  (if (or (fx< B 2) (fx> B +lineage-max-b+) (fx<= max-blks 0) (not (fx= tpb 16))
          (fx< (s32vector-length pt-s32) (fx* B max-blks))
          (fx< (u32vector-length pos-u32) B)
          (fx< (u32vector-length out-rows-u32) 512)
          (fx< (u32vector-length out-sh-u32) +lineage-max-groups+)
          (fx< (u64vector-length meta-u64) 3))
    0
    (let ((sorted (make-u32vector B 0)))
      (let init ((i 0))
        (when (fx< i B)
          (u32vector-set! sorted i i)
          (init (fx+ i 1))))
      ;; Deterministic insertion sort
      (let sort-i ((i 1))
        (when (fx< i B)
          (let ((key (u32vector-ref sorted i)))
            (let sort-j ((j i))
              (if (and (fx> j 0)
                       (fx< (%lc-cmp-rows pt-s32 pos-u32 key (u32vector-ref sorted (fx- j 1)) max-blks tpb) 0))
                (begin
                  (u32vector-set! sorted j (u32vector-ref sorted (fx- j 1)))
                  (sort-j (fx- j 1)))
                (u32vector-set! sorted j key))))
          (sort-i (fx+ i 1))))
      ;; Partition into maximal clusters
      (let ((cl-start (make-u32vector B 0))
            (cl-len   (make-u32vector B 0))
            (n-cl     0)
            (max-cl   0))
        (let part ((i 0))
          (when (fx< i B)
            (let ((si (u32vector-ref sorted i)))
              (let adv ((j (fx+ i 1)))
                (if (and (fx< j B)
                         (fx>= (%lc-lcp-phys pt-s32 pos-u32 si (u32vector-ref sorted j) max-blks tpb)
                               +lineage-min-shared+))
                  (adv (fx+ j 1))
                  (let ((len (fx- j i)))
                    (u32vector-set! cl-start n-cl i)
                    (u32vector-set! cl-len n-cl len)
                    (when (fx> len max-cl) (set! max-cl len))
                    (set! n-cl (fx+ n-cl 1))
                    (part j)))))))
        (let ((tg-rows  (if (fx<= max-cl 4) 4 8))
              (n-groups 0)
              (saved    0)
              (active   0)
              (overflow #f))
          (let emit-c ((c 0))
            (when (and (not overflow) (fx< c n-cl))
              (let emit-g ((pos (u32vector-ref cl-start c))
                           (rem (u32vector-ref cl-len c)))
                (when (and (not overflow) (fx> rem 0))
                  (if (fx>= n-groups +lineage-max-groups+)
                    (set! overflow #t)
                    (let* ((cnt  (fxmin rem tg-rows))
                           (base (fx* n-groups tg-rows)))
                      (let fill ((k 0))
                        (when (fx< k tg-rows)
                          (u32vector-set! out-rows-u32 (fx+ base k)
                            (if (fx< k cnt) (u32vector-ref sorted (fx+ pos k)) +u32-max+))
                          (fill (fx+ k 1))))
                      (let ((sh (if (fx< cnt 2)
                                  0
                                  (let ((r0 (u32vector-ref sorted pos)))
                                    (let min-k ((k 1) (cur (%lc-lcp-phys pt-s32 pos-u32 r0 (u32vector-ref sorted (fx+ pos 1)) max-blks tpb)))
                                      (if (or (fx>= k cnt) (fx= cur 0))
                                        cur
                                        (let ((lcp (%lc-lcp-phys pt-s32 pos-u32 r0 (u32vector-ref sorted (fx+ pos k)) max-blks tpb)))
                                          (min-k (fx+ k 1) (fxmin cur lcp)))))))))
                        (u32vector-set! out-sh-u32 n-groups sh)
                        (when (and (fx>= cnt 2) (fx>= sh +lineage-min-shared+))
                          (set! saved (+ saved (* (fx- cnt 1) sh)))
                          (set! active 1))
                        (set! n-groups (fx+ n-groups 1))
                        (emit-g (fx+ pos cnt) (fx- rem cnt)))))))
              (emit-c (fx+ c 1))))
          (if overflow
            0
            (begin
              (u64vector-set! meta-u64 0 tg-rows)
              (u64vector-set! meta-u64 1 n-groups)
              (u64vector-set! meta-u64 2 saved)
              active)))))))

;; ---------------------------------------------------------------------------
;; 4. Stateless PLAS / FIFO Step Evaluator (1 FFI -> pure Scheme)
;; ---------------------------------------------------------------------------

(def (%plas-better? att-a arr-a id-a att-b arr-b id-b use-plas?)
  (if use-plas?
    (cond ((not (= att-a att-b)) (< att-a att-b))
          ((not (= arr-a arr-b)) (< arr-a arr-b))
          (else (< id-a id-b)))
    (if (not (= arr-a arr-b)) (< arr-a arr-b) (< id-a id-b))))

(def (plas-step-arrays! (n-progs : :fixnum) (act-s32 : :s32vector)
                             (pid-u32 : :u32vector) (att-u32 : :u32vector)
                             (rem-u32 : :u32vector) (arr-u64 : :u64vector)
                             (budget : :fixnum) (use-plas : :fixnum)
                             (out-u32 : :u32vector) (out-off : :fixnum) (out-cap : :fixnum))
  (let ((olen (u32vector-length out-u32)))
    (if (or (fx<= n-progs 0) (fx<= budget 0) (fx<= out-cap 0)
            (fx> n-progs (s32vector-length act-s32))
            (fx> n-progs (u32vector-length pid-u32))
            (fx> n-progs (u32vector-length att-u32))
            (fx> n-progs (u32vector-length rem-u32))
            (fx> n-progs (u64vector-length arr-u64))
            (fx< out-off 0) (fx>= out-off olen))
      0
      (let* ((eff-cap    (fxmin out-cap (fx- olen out-off)))
             (eff-budget (fxmin budget (fxmin n-progs eff-cap)))
             (chosen     (make-u8vector n-progs 0))
             (plas?      (not (fx= use-plas 0))))
        (let slot-lp ((slot 0) (picked 0))
          (if (fx>= slot eff-budget)
            picked
            (let ((best
                   (let find-lp ((i 0) (b -1))
                     (if (fx>= i n-progs)
                       b
                       (if (or (fx= (s32vector-ref act-s32 i) 0)
                               (= (u32vector-ref rem-u32 i) 0)
                               (not (fx= (u8vector-ref chosen i) 0)))
                         (find-lp (fx+ i 1) b)
                         (if (or (fx< b 0)
                                 (%plas-better? (u32vector-ref att-u32 i) (u64vector-ref arr-u64 i) (u32vector-ref pid-u32 i)
                                                (u32vector-ref att-u32 b) (u64vector-ref arr-u64 b) (u32vector-ref pid-u32 b)
                                                plas?))
                           (find-lp (fx+ i 1) i)
                           (find-lp (fx+ i 1) b)))))))
              (if (fx< best 0)
                picked
                (let ((cur-att (u32vector-ref att-u32 best))
                      (cur-rem (u32vector-ref rem-u32 best)))
                  (u8vector-set! chosen best 1)
                  (u32vector-set! out-u32 (fx+ out-off picked) (u32vector-ref pid-u32 best))
                  (when (< cur-att +u32-max+)
                    (u32vector-set! att-u32 best (+ cur-att 1)))
                  (let ((nrem (- cur-rem 1)))
                    (u32vector-set! rem-u32 best nrem)
                    (when (= nrem 0)
                      (s32vector-set! act-s32 best 0)))
                  (slot-lp (fx+ slot 1) (fx+ picked 1)))))))))))

(defstruct plas-sched
  (max-progs
   last-picked-count
   last-picked
   active
   prog-id
   attained
   remaining
   arrival)
  final: #t)

(def (plas-create (max-progs : :fixnum))
  (if (fx<= max-progs 0)
    #f
    (make-plas-sched
      max-progs
      0
      (make-u32vector max-progs 0)
      (make-s32vector max-progs 0)
      (make-u32vector max-progs 0)
      (make-u32vector max-progs 0)
      (make-u32vector max-progs 0)
      (make-u64vector max-progs 0))))

(def (plas-destroy! s) => :void
  (void))

(def (plas-submit! s prog-id remaining-tokens arrival-step)
  (if (or (not (plas-sched? s)) (<= remaining-tokens 0))
    0
    (let ((n   (plas-sched-max-progs s))
          (act (plas-sched-active s))
          (pid (plas-sched-prog-id s)))
      (let lp ((i 0) (free -1))
        (if (fx>= i n)
          (if (fx< free 0)
            0
            (begin
              (s32vector-set! act free 1)
              (u32vector-set! pid free prog-id)
              (u32vector-set! (plas-sched-attained s) free 0)
              (u32vector-set! (plas-sched-remaining s) free remaining-tokens)
              (u64vector-set! (plas-sched-arrival s) free arrival-step)
              1))
          (if (not (fx= (s32vector-ref act i) 0))
            (if (= (u32vector-ref pid i) prog-id)
              0
              (lp (fx+ i 1) free))
            (lp (fx+ i 1) (if (fx< free 0) i free))))))))

(def (plas-step! s (token-budget : :fixnum) (use-plas : :fixnum))
  (if (or (not (plas-sched? s)) (fx<= token-budget 0))
    0
    (let ((picked (plas-step-arrays!
                    (plas-sched-max-progs s)
                    (plas-sched-active s)
                    (plas-sched-prog-id s)
                    (plas-sched-attained s)
                    (plas-sched-remaining s)
                    (plas-sched-arrival s)
                    token-budget
                    use-plas
                    (plas-sched-last-picked s)
                    0
                    (plas-sched-max-progs s))))
      (set! (plas-sched-last-picked-count s) picked)
      picked)))

(def (plas-last-picked-at s (idx : :fixnum))
  (if (or (not (plas-sched? s)) (fx< idx 0) (fx>= idx (plas-sched-last-picked-count s)))
    0
    (u32vector-ref (plas-sched-last-picked s) idx)))

(def (%run-plas-sim-p95 (n-mono : :fixnum) (n-short : :fixnum) (budget : :fixnum) (use-plas : :fixnum))
  (let* ((sched (plas-create (fx+ (fx+ n-mono n-short) 8)))
         (lat   (make-u32vector n-short 0))
         (done  (make-u32vector n-short 0)))
    (let init ((i 0))
      (when (fx< i n-mono)
        (plas-submit! sched (fx+ 1000 i) 256 0)
        (init (fx+ i 1))))
    (let sim ((sub 0) (comp 0) (step 0))
      (when (and (fx< comp n-short) (fx< step 100000))
        (let sub-lp ((s sub))
          (if (and (fx< s n-short) (fx>= step (fx+ 20 s)))
            (begin
              (plas-submit! sched s 12 step)
              (sub-lp (fx+ s 1)))
            (let ((picked (plas-step! sched budget use-plas)))
              (unless (and (fx= picked 0) (fx= s n-short))
                (let ((nstep (fx+ step 1)))
                  (let k-lp ((k 0) (c comp))
                    (if (fx>= k picked)
                      (sim s c nstep)
                      (let ((pid (plas-last-picked-at sched k)))
                        (if (fx< pid n-short)
                          (let ((nd (fx+ (u32vector-ref done pid) 1)))
                            (u32vector-set! done pid nd)
                            (if (fx= nd 12)
                              (begin
                                (u32vector-set! lat pid (fx- nstep (fx+ 20 pid)))
                                (k-lp (fx+ k 1) (fx+ c 1)))
                              (k-lp (fx+ k 1) c)))
                          (k-lp (fx+ k 1) c))))))))))))
    (let* ((xs   (let to-ls ((i 0) (acc '()))
                   (if (fx>= i n-short) acc (to-ls (fx+ i 1) (cons (u32vector-ref lat i) acc)))))
           (sxs  (list-sort < xs))
           (idx  (fxmin (fx- n-short 1) (quotient (* n-short 95) 100)))
           (p95  (list-ref sxs idx)))
      (if (> p95 0) p95 1))))

(def (plas-bench-vs-fifo-x100 (n-mono : :fixnum) (n-short : :fixnum) (budget : :fixnum))
  (if (or (fx<= n-mono 0) (fx<= n-short 0) (fx<= budget 0))
    100
    (let ((p95-fifo (%run-plas-sim-p95 n-mono n-short budget 0))
          (p95-plas (%run-plas-sim-p95 n-mono n-short budget 1)))
      (quotient (* p95-fifo 100) p95-plas))))

;; ---------------------------------------------------------------------------
;; 5. Blockwise Signed FWHT Hadamard Rotation (1 FFI -> pure Scheme)
;; ---------------------------------------------------------------------------

(def (fwht-f32! (x : :f32vector) signs (out : :f32vector)
                     (B : :fixnum) (width : :fixnum) (block : :fixnum) (inverse : :fixnum))
  (let ((n (fx* B width)))
    (if (or (fx<= B 0) (fx<= width 0) (fx<= block 0)
            (fx> block (arithmetic-shift 1 20))
            (not (fx= (fxand block (fx- block 1)) 0))
            (not (fx= (fxmodulo width block) 0))
            (fx< (f32vector-length x) n)
            (fx< (f32vector-length out) n)
            (and (f32vector? signs) (fx< (f32vector-length signs) width)))
      0
      (let* ((inv-sqrt (fl/ 1.0 (flsqrt (exact->inexact block))))
             (n-blk    (fxquotient width block))
             (has-s?   (f32vector? signs))
             (inv?     (not (fx= inverse 0))))
        (let row-lp ((r 0))
          (when (fx< r B)
            (let ((row-off (fx* r width)))
              (cond
               ((and (not inv?) has-s?)
                (let mul-lp ((i 0))
                  (when (fx< i width)
                    (f32vector-set! out (fx+ row-off i)
                      (fl* (f32vector-ref x (fx+ row-off i)) (f32vector-ref signs i)))
                    (mul-lp (fx+ i 1)))))
               ((not (eq? x out))
                (subf32vector-move! x row-off (fx+ row-off width) out row-off)))
              (let blk-lp ((blk 0))
                (when (fx< blk n-blk)
                  (let ((voff (fx+ row-off (fx* blk block))))
                    (let len-lp ((len 1))
                      (when (fx< len block)
                        (let ((step (fxarithmetic-shift len 1)))
                          (let i-lp ((i 0))
                            (when (fx< i block)
                              (let j-lp ((j 0))
                                (when (fx< j len)
                                  (let* ((p0 (fx+ voff (fx+ i j)))
                                         (p1 (fx+ p0 len))
                                         (a  (f32vector-ref out p0))
                                         (b  (f32vector-ref out p1)))
                                    (f32vector-set! out p0 (fl+ a b))
                                    (f32vector-set! out p1 (fl- a b)))
                                  (j-lp (fx+ j 1))))
                              (i-lp (fx+ i step)))))
                        (len-lp (fxarithmetic-shift len 1))))
                    (let sc-lp ((i 0))
                      (when (fx< i block)
                        (let ((p (fx+ voff i)))
                          (f32vector-set! out p (fl* (f32vector-ref out p) inv-sqrt)))
                        (sc-lp (fx+ i 1)))))
                  (blk-lp (fx+ blk 1))))
              (when (and inv? has-s?)
                (let mul2-lp ((i 0))
                  (when (fx< i width)
                    (let ((p (fx+ row-off i)))
                      (f32vector-set! out p (fl* (f32vector-ref out p) (f32vector-ref signs i))))
                    (mul2-lp (fx+ i 1))))))
            (row-lp (fx+ r 1))))
        1))))

;; ---------------------------------------------------------------------------
;; 6. Castagnoli CRC32C (re-exported directly from `Std.Algorithms` content-packstore)
;; ---------------------------------------------------------------------------

;; ---------------------------------------------------------------------------
;; 7. Crash-Safe Atomic Monotonic Epoch Ledger (2 FFI -> pure Scheme stdlib)
;; ---------------------------------------------------------------------------

(def +epoch-ledger-magic+ (string->utf8 "KONTEP01"))
(def %epoch-ledger-mu     (make-completion-fifo-gate 'kont-epoch-ledger))
(def %epoch-tmp-seq-b     (make-atomic-fxbox 0))

(def (%next-epoch-tmp-seq!)
  (atomic-fxbox-fetch-add! %epoch-tmp-seq-b 1 (memory-order relaxed)))

(def (%u8-prefix-eq? a b n)
  (let lp ((i 0))
    (cond ((fx>= i n) #t)
          ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
          (else #f))))

(def (epoch-ledger-read path)
  (if (or (not (string? path)) (= (string-length path) 0))
    -1
    (let ((fi (with-catch %container-lineage-ops-record-fault-false! (lambda () (host-storage-file-info path #f)))))
      (if (not fi)
        0
        (if (or (not (eq? (host-file-info-type fi) 'regular))
                (not (= (host-file-info-size fi) 24)))
          -1
          (with-catch
            %container-lineage-ops-record-fault-neg1!
            (lambda ()
              (let ((buf (make-u8vector 24 0)))
                (host-storage-call-with-input-file (list path: path)
                  (lambda (port)
                    (let ((n (host-port-read-subu8vector! buf 0 24 port)))
                      (if (not (= n 24))
                        -1
                        (if (not (%u8-prefix-eq? buf +epoch-ledger-magic+ 8))
                          -1
                          (let* ((ep  (u8vector-u64-ref buf 8 little))
                                 (inv (u8vector-u64-ref buf 16 little))
                                 (exp (bitwise-and (bitwise-not ep) +u64-max+)))
                            (if (or (= ep 0) (not (= inv exp)) (> ep +i64-max+))
                              -1
                              ep)))))))))))))))

(def (epoch-ledger-persist! path new-epoch)
  (if (or (not (string? path)) (= (string-length path) 0)
          (not (exact-integer? new-epoch)) (<= new-epoch 0) (> new-epoch +i64-max+))
    -1
    (with-completion-fifo-gate %epoch-ledger-mu
      (let ((cur (epoch-ledger-read path)))
        (cond
         ((< cur 0) -1)
         ((and (> cur 0) (<= new-epoch cur)) -2)
         (else
          (let ((tmp (string-append path ".tmp." (number->string (host-process-current-pid)) "."
                                    (number->string (%next-epoch-tmp-seq!))))
                (buf (make-u8vector 24 0)))
            (subu8vector-move! +epoch-ledger-magic+ 0 8 buf 0)
            (u8vector-u64-set! buf 8 new-epoch little)
            (u8vector-u64-set! buf 16 (bitwise-and (bitwise-not new-epoch) +u64-max+) little)
            (with-catch
              (lambda (_)
                (with-catch %container-lineage-ops-record-fault! (lambda () (host-storage-delete-file tmp)))
                -1)
              (lambda ()
                (host-storage-call-with-output-file (list path: tmp create: 'maybe truncate: #t)
                  (lambda (port)
                    (host-port-write-subu8vector! buf 0 24 port)
                    (force-output port)))
                (host-storage-rename-file tmp path)
                new-epoch)))))))))

;; ---------------------------------------------------------------------------
;; 8. Static Per-Wave Capability Bitmasks (replaces 7 c-kont-*-caps FFI)
;; ---------------------------------------------------------------------------

(def (vpt-megawave-cap-mask)
  (if (eq? (host-os-port-kind) 'macos) 15 3))

;; czw/e2e/tpr/erw-cap-mask imported from runtime/substrate-actuators/host-os-probe

(def (cgw-cap-mask)
  (if (eq? (host-os-port-kind) 'macos) 31 24))

(def (gss-cap-mask) 31)

;; Register PLAS benchmark slice into Tier-1 blind substrate registry (Theorem 61).
(register-substrate-plas-capability!
  (make-substrate-plas-capability
    'runtime-emmu-kv-container-lineage-ops
    plas-bench-vs-fifo-x100))
