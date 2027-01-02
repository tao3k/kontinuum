;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Symmetric High-Speed Receive-Side Batch Rehydration Pipeline (`batch-rx-stream.ss`).
;;;
;;; Dual of `batch-stream.ss` over `(actor-protocol +staging-transport)`:
;;;   - Two-phase strictly Fail-Closed Plane-A isolation: verifies ALL frames in a batch
;;;     (`KWAV` magic, bucket bounds, Law-3 `risk <= 105`, zero-bignum FNV-64 limbs, 16B
;;;     raw-slab prefix, `KVC1` header) AND decodes via `StagingKvCodec.` into disjoint
;;;     pooled buffers BEFORE touching `dedup-cells` or `emmu-arena-runtime`.
;;;   - Self-throttling 4-way SMP disjoint-slice fan-out keeps each frame L1-hot across
;;;     `mmap read_slice -> FNV-64 -> StagingKvCodec. decode` with 0 oversubscription.
;;;   - Atomic `emmu-arena-runtime` rollback on arena capacity exhaustion (`0` slab leaks).
;;;   - Strictly ZERO C/FFI imports, ZERO OS mutexes, ZERO `thread-sleep!`, `< 400` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
                 +kv-codec-hdr-bytes+ staging-kv-header-valid? staging-kv-decode-into!
                 staging-kv-decode-prevalidated-into!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 emmu-slab-arena emmu-slab-arena? emmu-slab-arena-bytes-per-block
                 emmu-arena-direct-fill-capable? emmu-slab-alloc-and-fill-batch!
                 emmu-slab-alloc-and-write-batch! emmu-slab-release-batch!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
                 make-slab-pool slab-pool-acquire! slab-pool-release!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 blind-interconnect-endpoint blind-interconnect-endpoint-still-buf
                 interconnect-ep-read-slice!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+ +staging-kwav-magic+ +staging-law3-risk-cap-mnats+
                 staging-bucket-frame-bytes staging-bucket-max-payload staging-compute-payload-fnv64-limbs)
        "./objects.ss"
        "./ensemble-wire-adapter.ss")

(export +staging-rx-batch-max-frames+
        (struct-out staging-batch-rx-receipt)
        staging-rx-workbook-pool-stats
        staging-rx-verify-and-decode-frames-batch!
        staging-rx-rehydrate-from-endpoint-batch!)

(def (%rx-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def +staging-rx-batch-max-frames+ 32)
(def +rx-workbook-pool-cap+        (%rx-pow2-cap (fx* 2 (##current-vm-processor-count)) 8 128))
(def +rx-workbook-pool-mask+       (fx- +rx-workbook-pool-cap+ 1))
(def +rx-scratch-pool-cap+         (%rx-pow2-cap (fx* 32 (##current-vm-processor-count)) 128 1024))
(def +rx-scratch-pool-prewarm+     (%rx-pow2-cap (##current-vm-processor-count) 8 64))
(def +rx-scratch-slab-bytes+       65616)
(def +rx-b0-frame-bytes+           (staging-bucket-frame-bytes 0))
;; Geometry-derived native -O2 SMP fan-out floors (Bucket-1 = 64 KiB decode, 2x Bucket-1 = 128 KiB verify).
(def +rx-smp-decode-min-bytes+     (staging-bucket-frame-bytes 1))
(def +rx-smp-min-bytes+            (fx* 2 (staging-bucket-frame-bytes 1)))

;; Per-slot Stage-A verification/decode status codes (unboxed fixnums).
(def +rx-st-ok+        0)
(def +rx-st-integrity+ 1)
(def +rx-st-law3+      2)
(def +rx-st-fnv64+     3)
(def +rx-st-decode+    4)

(defstruct staging-batch-rx-receipt
  ((status : :symbol) (blocks-total : :fixnum) (blocks-admitted : :fixnum)
   (blocks-deduped : :fixnum) (blocks-rejected : :fixnum)
   (wire-bytes-total : :fixnum) (decoded-bytes-total : :fixnum)
   (slab-ids : :s32vector) (stream-ids : :s32vector) (block-indices : :s32vector))
  id: tao3k/kontinuum#staging-batch-rx-receipt final: #t)

(defstruct staging-rx-workbook
  ((st : :s32vector) (sids : :s32vector) (bidxs : :s32vector) (wlens : :s32vector)
   (origs : :s32vector) (koffs : :s32vector) (eseqs : :vector)
   (fbufs : :vector) (b0-fbufs : :vector) (fpld : :u8vector) (dbufs : :vector) (dpld : :u8vector)
   (cbufs : :vector) (clens : :s32vector) (cidxs : :s32vector) (csrcs : :s32vector)
   (cbids : :s32vector) (pool-slot : :fixnum))
  id: tao3k/kontinuum#staging-rx-workbook final: #t)

(def %rx-wb-slots       (make-vector +rx-workbook-pool-cap+ #f))
(def %rx-wb-busy        (make-vector +rx-workbook-pool-cap+ #f))
(let ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8))))
  (let init-rx ((i 0))
    (when (fx< i +rx-workbook-pool-cap+)
      (let* ((cell (##still-copy (make-vector clw 0))) (b (##still-copy (make-atomic-fxbox 0))))
        (##unchecked-structure-set! b cell 1 #f #f) (vector-set! %rx-wb-busy i (:- b AtomicFxBox)))
      (init-rx (fx+ i 1)))))
(def %rx-wb-hits-af     (make-atomic-fxbox 0))
(def %rx-wb-misses-af   (make-atomic-fxbox 0))
(def %rx-smp-active-af  (make-atomic-fxbox 0))
(def %rx-inflight-af    (make-atomic-fxbox 0))
(def %rx-frame-pool     (make-slab-pool +rx-scratch-slab-bytes+ +rx-scratch-pool-cap+ prewarm: +rx-scratch-pool-prewarm+))
(def %rx-decode-pool    (make-slab-pool +rx-scratch-slab-bytes+ +rx-scratch-pool-cap+ prewarm: +rx-scratch-pool-prewarm+))

;; Concurrency-aware self-throttling 4-way SMP fan-out: boosts single-stream bursts (`inflight <= 1`),
;; disables nested `spawn`/`thread-join!` when multiple N:M Actors already saturate 8/12 cores.
(def (%rx-run-smp-slices! (k : :fixnum) (slice-fn : :procedure)) => :void
  (let ((procs (##current-vm-processor-count)))
    (if (and (##fx>= procs 2) (##fx>= k 16)
             (##fx<= (atomic-fxbox-ref %rx-inflight-af (memory-order acquire)) 1)
             (##fx= (atomic-fxbox-compare-and-swap! %rx-smp-active-af 0 1 (memory-order acquire-release)) 0))
      (with-cleanup-fast
        (atomic-fxbox-set! %rx-smp-active-af 0 (memory-order release))
        (let* ((nw (if (##fx> procs 4) 4 procs)) (ts (make-vector (##fx- nw 1) #f)))
          (let sp ((w 1))
            (when (##fx< w nw)
              (##vector-set! ts (##fx- w 1)
                (spawn slice-fn (##fxquotient (##fx* w k) nw) (##fxquotient (##fx* (##fx+ w 1) k) nw)))
              (sp (##fx+ w 1))))
          (slice-fn 0 (##fxquotient k nw))
          (let jn ((i 0))
            (when (##fx< i (##fx- nw 1)) (thread-join! (##vector-ref ts i)) (jn (##fx+ i 1))))))
      (slice-fn 0 k)))
  (void))

(def (%new-rx-workbook (slot : :fixnum := -1)) => staging-rx-workbook
  (make-staging-rx-workbook
    (make-s32vector 32 0) (make-s32vector 32 0) (make-s32vector 32 0)
    (make-s32vector 32 0) (make-s32vector 32 0) (make-s32vector 32 0) (make-vector 32 0)
    (make-vector 32 #f) (make-vector 32 #f) (make-u8vector 32 0) (make-vector 32 #f) (make-u8vector 32 0)
    (make-vector 32 #f) (make-s32vector 32 0) (make-s32vector 32 0) (make-s32vector 32 0) (make-s32vector 32 -1) slot))

(def (%rx-wb-b0-fbuf! (wb : staging-rx-workbook) (j : :fixnum)) => :u8vector
  (let* ((bv (staging-rx-workbook-b0-fbufs wb)) (cur (##vector-ref bv j)))
    (if (u8vector? cur) (:- cur :u8vector)
      (let ((nb (make-u8vector +rx-b0-frame-bytes+))) (##vector-set! bv j nb) nb))))

;; Lock-free 32-slot 128B-isolated thread-hash-striped RX workbook pool (0 `LFQueue` contention).
(def (%acquire-rx-workbook!) => staging-rx-workbook
  (let ((start (##fxand (:- (eq?-hash (current-thread)) :fixnum) +rx-workbook-pool-mask+)))
    (let scan ((step 0)) => staging-rx-workbook
      (if (##fx>= step +rx-workbook-pool-cap+)
        (begin (atomic-fxbox-fetch-add! %rx-wb-misses-af 1 (memory-order relaxed)) (%new-rx-workbook -1))
        (let* ((idx (##fxand (##fx+ start step) +rx-workbook-pool-mask+))
               (bf  (:- (##vector-ref %rx-wb-busy idx) AtomicFxBox)))
          (if (##fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
            (let ((cur (##vector-ref %rx-wb-slots idx)))
              (if (staging-rx-workbook? cur)
                (begin (atomic-fxbox-fetch-add! %rx-wb-hits-af 1 (memory-order relaxed)) (:- cur staging-rx-workbook))
                (let ((fresh (%new-rx-workbook idx)))
                  (##vector-set! %rx-wb-slots idx fresh)
                  (atomic-fxbox-fetch-add! %rx-wb-misses-af 1 (memory-order relaxed))
                  fresh)))
            (scan (##fx+ step 1))))))))

(def (%release-rx-workbook! (wb : staging-rx-workbook)) => :void
  (using (w wb :- staging-rx-workbook)
    (let clr ((i 0))
      (when (##fx< i 32)
        (##vector-set! w.fbufs i #f) (##vector-set! w.dbufs i #f)
        (##vector-set! w.cbufs i #f) (##vector-set! w.eseqs i 0)
        (clr (##fx+ i 1))))
    (when (and (##fx>= w.pool-slot 0) (##fx< w.pool-slot +rx-workbook-pool-cap+))
      (atomic-fxbox-set! (:- (##vector-ref %rx-wb-busy w.pool-slot) AtomicFxBox) 0 (memory-order release))))
  (void))

(def (staging-rx-workbook-pool-stats) => :list
  (let ((pooled (let lp ((i 0) (c 0))
                  (if (##fx>= i +rx-workbook-pool-cap+) c
                    (lp (##fx+ i 1)
                        (if (and (staging-rx-workbook? (##vector-ref %rx-wb-slots i))
                                 (##fx= (atomic-fxbox-ref (:- (##vector-ref %rx-wb-busy i) AtomicFxBox) (memory-order acquire)) 0))
                          (##fx+ c 1) c))))))
    `((pooled . ,pooled)
      (hits . ,(atomic-fxbox-ref %rx-wb-hits-af (memory-order acquire)))
      (misses . ,(atomic-fxbox-ref %rx-wb-misses-af (memory-order acquire))))))

(defrules %rx-u32 ()
  ((_ u off)
   (let ((o off))
     (##fxior (##u8vector-ref u o)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 1)) 8)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 2)) 16)
              (##fxarithmetic-shift-left (##u8vector-ref u (##fx+ o 3)) 24)))))

(def (%rx-u64 (u : :u8vector) (off : :fixnum)) => :integer
  (let ((lo (%rx-u32 u off)) (hi (%rx-u32 u (##fx+ off 4))))
    (if (##fx= hi 0) lo
      (bitwise-ior (arithmetic-shift hi 32) lo))))

(def (%rx-item-fixnum vec (i : :fixnum) (dflt : :fixnum)) => :fixnum
  (cond ((s32vector? vec) (s32vector-ref vec i))
        ((vector? vec) (:- (##vector-ref vec i) :fixnum))
        (else dflt)))

;; Zero-bignum L1-hot single-frame KWAV verify + 16B prefix unpack + optional StagingKvCodec. decode.
;; When `dst` is `#f` (direct-into-arena mode), validates `KVC1` header + `orig <= max-orig` without
;; decoding into an intermediate scratch slab (decoded directly into borrow-pinned Plane-A slabs in Stage B2).
(def (%rx-verify-and-decode-slot!
       (w : staging-rx-workbook) (j : :fixnum)
       (fbuf : :u8vector) (base : :fixnum) (risk-cap : :integer)
       dst (max-orig : :fixnum)) => :void
  (let ((flen (##u8vector-length fbuf)))
    (if (or (##fx< base 0) (##fx> (##fx+ base +staging-envelope-bytes+) flen))
      (s32vector-set! (staging-rx-workbook-st w) j +rx-st-integrity+)
      (let* ((magic (%rx-u32 fbuf base))
             (bcls  (##u8vector-ref fbuf (##fx+ base 4)))
             (plen  (%rx-u32 fbuf (##fx+ base 8)))
             (mpay  (staging-bucket-max-payload bcls))
             (pbase (##fx+ base +staging-envelope-bytes+)))
        (cond
          ((or (not (##fx= magic +staging-kwav-magic+))
               (##fx< mpay 0) (##fx< plen +staging-raw-slab-prefix-bytes+)
               (##fx> plen mpay) (##fx> (##fx+ pbase plen) flen))
           (s32vector-set! (staging-rx-workbook-st w) j +rx-st-integrity+))
          ((let ((rlo (%rx-u32 fbuf (##fx+ base 24)))
                 (rhi (%rx-u32 fbuf (##fx+ base 28))))
             (or (not (##fx= rhi 0)) (> rlo risk-cap)))
           (s32vector-set! (staging-rx-workbook-st w) j +rx-st-law3+))
          (else
           (let ((exp-lo (%rx-u32 fbuf (##fx+ base 48)))
                 (exp-hi (%rx-u32 fbuf (##fx+ base 52))))
             (let-values (((hi lo) (staging-compute-payload-fnv64-limbs fbuf pbase plen)))
               (if (not (and (##fx= hi exp-hi) (##fx= lo exp-lo)))
                 (s32vector-set! (staging-rx-workbook-st w) j +rx-st-fnv64+)
                 (let* ((sid  (%rx-u32 fbuf pbase))
                        (bidx (%rx-u32 fbuf (##fx+ pbase 4)))
                        (wlen (%rx-u32 fbuf (##fx+ pbase 12)))
                        (koff (##fx+ pbase +staging-raw-slab-prefix-bytes+)))
                   (if (or (not (##fx= (##fx+ +staging-raw-slab-prefix-bytes+ wlen) plen))
                           (not (staging-kv-header-valid? fbuf koff wlen)))
                     (s32vector-set! (staging-rx-workbook-st w) j +rx-st-integrity+)
                     (if (not dst)
                       (let ((orig (%rx-u32 fbuf (##fx+ koff 8))))
                         (if (or (##fx< orig 0) (##fx> orig max-orig))
                           (s32vector-set! (staging-rx-workbook-st w) j +rx-st-decode+)
                           (begin
                             (s32vector-set! (staging-rx-workbook-st w) j +rx-st-ok+)
                             (s32vector-set! (staging-rx-workbook-sids w) j sid)
                             (s32vector-set! (staging-rx-workbook-bidxs w) j bidx)
                             (s32vector-set! (staging-rx-workbook-wlens w) j wlen)
                             (s32vector-set! (staging-rx-workbook-origs w) j orig)
                             (s32vector-set! (staging-rx-workbook-koffs w) j koff)
                             (##vector-set! (staging-rx-workbook-eseqs w) j (%rx-u64 fbuf (##fx+ base 16))))))
                       (let-values (((orig _stratum _cid) (staging-kv-decode-into! fbuf koff wlen (:- dst :u8vector) 0)))
                         (if (##fx< orig 0)
                           (s32vector-set! (staging-rx-workbook-st w) j +rx-st-decode+)
                           (begin
                             (s32vector-set! (staging-rx-workbook-st w) j +rx-st-ok+)
                             (s32vector-set! (staging-rx-workbook-sids w) j sid)
                             (s32vector-set! (staging-rx-workbook-bidxs w) j bidx)
                             (s32vector-set! (staging-rx-workbook-wlens w) j wlen)
                             (s32vector-set! (staging-rx-workbook-origs w) j orig)
                             (s32vector-set! (staging-rx-workbook-koffs w) j koff)
                             (##vector-set! (staging-rx-workbook-eseqs w) j (%rx-u64 fbuf (##fx+ base 16)))))))))))))))))
  (void))

;; Lock-free CAS `epoch_seq` dedup check matching `staging-transport-admit-rx-frame!`.
(def (%rx-try-admit-dedup! (ep : staging-transport-endpoint) (eseq : :integer)) => :boolean
  (let* ((cells (staging-transport-endpoint-dedup-cells ep))
         (dmask (##fx- (##vector-length cells) 1))
         (idx   (fxand (if (fixnum? eseq) (##fxand eseq #xFFFF) (:- (bitwise-and eseq #xFFFF) :fixnum)) dmask))
         (cell  (:- (##vector-ref cells idx) AtomicBox)))
    (let cas-lp ()
      (let ((prev (atomic-box-ref cell (memory-order acquire))))
        (cond
          ((and (integer? prev) (= prev eseq)) #f)
          ((eq? (atomic-box-compare-and-swap! cell prev eseq (memory-order acquire-release)) prev) #t)
          (else (cas-lp)))))))

(def (%rx-rollback-slabs! arena (slabs : :s32vector) (base : :fixnum) (cnt : :fixnum)) => :void
  (when (and (emmu-slab-arena? arena) (##fx> cnt 0))
    (emmu-slab-release-batch! arena slabs cnt base)
    (let clr ((i 0))
      (when (##fx< i cnt)
        (s32vector-set! slabs (##fx+ base i) -1)
        (clr (##fx+ i 1)))))
  (void))

(def (%rx-fail-status-sym (st : :fixnum)) => :symbol
  (cond ((##fx= st +rx-st-law3+) 'fail-closed-law3)
        ((##fx= st +rx-st-fnv64+) 'fail-closed-fnv64)
        ((##fx= st +rx-st-decode+) 'fail-closed-decode)
        (else 'fail-closed-integrity)))

;; Core two-phase Fail-Closed SMP batch verifier, decoder & atomic Plane-A rehydrator.
(def (%rx-process-batch!
       (ep : staging-transport-endpoint) (arena : :t)
       (n : :fixnum) (source-kind : :symbol)
       (frames-or-offs : :t) (offs-or-lens : :t)
       (dst-slabs-opt : :t) (risk-cap : :integer)
       (dedup? : :boolean) (chunk-cap : :fixnum)
       (out-slabs-opt : :t := #f) (out-sids-opt : :t := #f)
       (out-bidxs-opt : :t := #f) (out-base-opt : :fixnum := 0)) => staging-batch-rx-receipt
  (using (e ep :- staging-transport-endpoint)
    (if (fx<= n 0)
      (make-staging-batch-rx-receipt 'fail-closed-empty 0 0 0 0 0 0 '#s32() '#s32() '#s32())
      (let* ((cap       (fxmax 1 (fxmin +staging-rx-batch-max-frames+ chunk-cap)))
             (use-arena? (emmu-slab-arena? arena))
             (has-dst?  (vector? dst-slabs-opt))
             (direct?   (and use-arena? (not has-dst?) (emmu-arena-direct-fill-capable? arena)))
             (arena-bpb (if use-arena? (emmu-slab-arena-bytes-per-block (:- arena emmu-slab-arena)) +rx-scratch-slab-bytes+))
             (ext-ok?   (and (s32vector? out-slabs-opt) (s32vector? out-sids-opt) (s32vector? out-bidxs-opt)
                             (##fx>= out-base-opt 0)
                             (##fx>= (s32vector-length (:- out-slabs-opt :s32vector)) (##fx+ out-base-opt n))
                             (##fx>= (s32vector-length (:- out-sids-opt :s32vector)) (##fx+ out-base-opt n))
                             (##fx>= (s32vector-length (:- out-bidxs-opt :s32vector)) (##fx+ out-base-opt n))))
             (obase     (if ext-ok? out-base-opt 0))
             (slab-ids  (if ext-ok? (:- out-slabs-opt :s32vector) (make-s32vector n -1)))
             (sids-out  (if ext-ok? (:- out-sids-opt :s32vector) (make-s32vector n 0)))
             (bidxs-out (if ext-ok? (:- out-bidxs-opt :s32vector) (make-s32vector n 0)))
             (wb        (%acquire-rx-workbook!)))
        (when ext-ok?
          (let ini ((i 0))
            (when (##fx< i n) (s32vector-set! slab-ids (##fx+ obase i) -1) (ini (##fx+ i 1)))))
        (atomic-fxbox-fetch-add! %rx-inflight-af 1 (memory-order relaxed))
        (with-cleanup-fast
          (begin (atomic-fxbox-fetch-add! %rx-inflight-af -1 (memory-order relaxed))
                 (%release-rx-workbook! wb))
          (using (w wb :- staging-rx-workbook)
            (let ((admitted 0) (deduped 0) (wire-tot 0) (dec-tot 0) (fail-st #f)
                  (sbuf (and (eq? source-kind 'endpoint)
                             (blind-interconnect-endpoint-still-buf e.fast-ep))))
              (let chunk-lp ((base 0))
                (when (and (not fail-st) (##fx< base n))
                  (let ((k (fxmin cap (fx- n base))))
                    (with-cleanup-fast
                      (let rel ((j 0))
                        (when (##fx< j k)
                          (when (and (##fx= (##u8vector-ref w.fpld j) 1) (u8vector? (##vector-ref w.fbufs j)))
                            (slab-pool-release! %rx-frame-pool (:- (##vector-ref w.fbufs j) :u8vector))
                            (##u8vector-set! w.fpld j 0))
                          (when (and (##fx= (##u8vector-ref w.dpld j) 1) (u8vector? (##vector-ref w.dbufs j)))
                            (slab-pool-release! %rx-decode-pool (:- (##vector-ref w.dbufs j) :u8vector))
                            (##u8vector-set! w.dpld j 0))
                          (##vector-set! w.fbufs j #f) (##vector-set! w.dbufs j #f)
                          (rel (##fx+ j 1))))
                      ;; Stage A1: Acquire disjoint pooled buffers (ZERO decode-pool churn in direct-into-arena mode).
                      (let ((chunk-bytes 0))
                        (let alp ((j 0))
                          (when (##fx< j k)
                            (let ((idx (##fx+ base j)))
                              (s32vector-set! w.st j +rx-st-integrity+)
                              (##u8vector-set! w.fpld j 0) (##u8vector-set! w.dpld j 0)
                              (cond
                                ((eq? source-kind 'frames)
                                 (set! chunk-bytes (##fx+ chunk-bytes (##u8vector-length (:- (##vector-ref (:- frames-or-offs :vector) idx) :u8vector)))))
                                (else
                                 (let ((flen (%rx-item-fixnum offs-or-lens idx 0)))
                                   (when (##fx> flen 0)
                                     (set! chunk-bytes (##fx+ chunk-bytes flen))
                                     (when (not (u8vector? sbuf))
                                       (if (##fx<= flen +rx-b0-frame-bytes+)
                                         (##vector-set! w.fbufs j (%rx-wb-b0-fbuf! wb j))
                                         (let-values (((fb fp?) (slab-pool-acquire! %rx-frame-pool flen)))
                                           (##vector-set! w.fbufs j fb)
                                           (when fp? (##u8vector-set! w.fpld j 1)))))))))
                              (cond
                                (has-dst? (##vector-set! w.dbufs j (##vector-ref (:- dst-slabs-opt :vector) idx)))
                                (direct?  (##vector-set! w.dbufs j #f))
                                (else
                                 (let-values (((db dp?) (slab-pool-acquire! %rx-decode-pool +rx-scratch-slab-bytes+)))
                                   (##vector-set! w.dbufs j db)
                                   (when dp? (##u8vector-set! w.dpld j 1))))))
                            (alp (##fx+ j 1))))
                        ;; Stage A2: L1-hot SMP disjoint-slice read + KWAV/Law3/FNV64 + KVC1 verify (and decode if pooled/dst).
                        (let ((work-slice!
                                (lambda (s e-idx)
                                  (let lp ((j s))
                                    (when (##fx< j e-idx)
                                      (let ((idx (##fx+ base j))
                                            (dst (##vector-ref w.dbufs j)))
                                        (cond
                                          ((eq? source-kind 'frames)
                                           (%rx-verify-and-decode-slot!
                                             wb j (:- (##vector-ref (:- frames-or-offs :vector) idx) :u8vector)
                                             (%rx-item-fixnum offs-or-lens idx 0) risk-cap dst arena-bpb))
                                          ((u8vector? sbuf)
                                           (%rx-verify-and-decode-slot!
                                             wb j sbuf (%rx-item-fixnum frames-or-offs idx -1) risk-cap dst arena-bpb))
                                          (else
                                           (let ((off  (%rx-item-fixnum frames-or-offs idx -1))
                                                 (flen (%rx-item-fixnum offs-or-lens idx 0))
                                                 (fb   (##vector-ref w.fbufs j)))
                                             (if (and (u8vector? fb) (##fx> flen 0)
                                                      (fx= (interconnect-ep-read-slice! e.fast-ep off (:- fb :u8vector) 0 flen) 0))
                                               (%rx-verify-and-decode-slot! wb j (:- fb :u8vector) 0 risk-cap dst arena-bpb)
                                               (s32vector-set! w.st j +rx-st-integrity+))))))
                                      (lp (##fx+ j 1)))))))
                          (if (##fx>= chunk-bytes +rx-smp-min-bytes+) (%rx-run-smp-slices! k work-slice!) (work-slice! 0 k))))
                      ;; Stage B1: Strict Fail-Closed Barrier BEFORE touching dedup-cells or Plane-A!
                      (let chk ((j 0))
                        (when (and (not fail-st) (##fx< j k))
                          (let ((st (s32vector-ref w.st j)))
                            (when (not (##fx= st +rx-st-ok+))
                              (if (##fx= st +rx-st-law3+)
                                (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
                                (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed)))
                              (set! fail-st (%rx-fail-status-sym st))))
                          (chk (##fx+ j 1))))
                      ;; Stage B2: Idempotent dedup + zero-copy borrow-guarded direct-into-arena decode (or pooled commit).
                      (when (not fail-st)
                        (let ((m 0) (chunk-dec 0))
                          (let com ((j 0))
                            (when (##fx< j k)
                              (let* ((idx  (##fx+ base j))
                                     (eseq (:- (##vector-ref w.eseqs j) :integer))
                                     (orig (s32vector-ref w.origs j))
                                     (wlen (s32vector-ref w.wlens j)))
                                (s32vector-set! sids-out (##fx+ obase idx) (s32vector-ref w.sids j))
                                (s32vector-set! bidxs-out (##fx+ obase idx) (s32vector-ref w.bidxs j))
                                (set! wire-tot (##fx+ wire-tot wlen))
                                (if (and dedup? (not (%rx-try-admit-dedup! ep eseq)))
                                  (begin
                                    (atomic-fxbox-fetch-add! e.dedup-hit-af 1 (memory-order relaxed))
                                    (set! deduped (##fx+ deduped 1)))
                                  (if use-arena?
                                    (begin
                                      (unless direct? (##vector-set! w.cbufs m (##vector-ref w.dbufs j)))
                                      (s32vector-set! w.clens m orig)
                                      (s32vector-set! w.cidxs m idx)
                                      (s32vector-set! w.csrcs m j)
                                      (set! m (##fx+ m 1))
                                      (set! chunk-dec (##fx+ chunk-dec orig)))
                                    (begin
                                      (set! admitted (##fx+ admitted 1))
                                      (set! dec-tot (##fx+ dec-tot orig))))))
                              (com (##fx+ j 1))))
                          (when (and use-arena? (##fx> m 0))
                            (let ((crc (if direct?
                                         (emmu-slab-alloc-and-fill-batch!
                                           arena m w.cbids 0
                                           (lambda (backing boff bpb bids bids-off cnt zbuf)
                                             (let ((dec-slice!
                                                     (lambda (s e-idx)
                                                       (let dlp ((i s))
                                                         (when (##fx< i e-idx)
                                                           (let* ((j    (s32vector-ref w.csrcs i))
                                                                  (idx  (##fx+ base j))
                                                                  (bid  (s32vector-ref bids (##fx+ bids-off i)))
                                                                  (doff (##fx+ boff (##fx* bid bpb)))
                                                                  (src  (cond ((eq? source-kind 'frames) (:- (##vector-ref (:- frames-or-offs :vector) idx) :u8vector))
                                                                              ((u8vector? sbuf) (:- sbuf :u8vector))
                                                                              (else (:- (##vector-ref w.fbufs j) :u8vector))))
                                                                  (koff (s32vector-ref w.koffs j))
                                                                  (orig (s32vector-ref w.origs j)))
                                                             (let-values (((dorig _st _cid) (staging-kv-decode-prevalidated-into! src koff backing doff)))
                                                               (if (not (##fx= dorig orig))
                                                                 (s32vector-set! w.st i +rx-st-decode+)
                                                                 (begin
                                                                   (s32vector-set! w.st i +rx-st-ok+)
                                                                   (when (##fx< orig bpb)
                                                                     (##subu8vector-move! zbuf 0 (##fx- bpb orig) backing (##fx+ doff orig)))))))
                                                           (dlp (##fx+ i 1)))))))
                                               (if (##fx>= (##fx* cnt bpb) +rx-smp-decode-min-bytes+)
                                                 (%rx-run-smp-slices! cnt dec-slice!)
                                                 (dec-slice! 0 cnt))
                                               (let vlp ((i 0))
                                                 (cond ((##fx>= i cnt) 0)
                                                       ((not (##fx= (s32vector-ref w.st i) +rx-st-ok+)) -1)
                                                       (else (vlp (##fx+ i 1))))))))
                                         (emmu-slab-alloc-and-write-batch! arena w.cbufs w.clens m w.cbids 0))))
                              (if (fx= crc 0)
                                (begin
                                  (let sc ((i 0))
                                    (when (##fx< i m)
                                      (s32vector-set! slab-ids (##fx+ obase (s32vector-ref w.cidxs i)) (s32vector-ref w.cbids i))
                                      (##vector-set! w.cbufs i #f) (sc (##fx+ i 1))))
                                  (set! admitted (##fx+ admitted m)) (set! dec-tot (##fx+ dec-tot chunk-dec)))
                                (begin
                                  (let clr ((i 0)) (when (##fx< i m) (##vector-set! w.cbufs i #f) (clr (##fx+ i 1))))
                                  (set! fail-st 'fail-closed-arena-full))))))))
                    (chunk-lp (##fx+ base k)))))
              (if fail-st
                (begin (%rx-rollback-slabs! arena slab-ids obase n)
                       (make-staging-batch-rx-receipt fail-st n 0 0 n 0 0 slab-ids sids-out bidxs-out))
                (begin
                  (when (fx> admitted 0)
                    (atomic-fxbox-fetch-add! e.plane-a-bytes-af dec-tot (memory-order release))
                    (atomic-fxbox-fetch-add! e.admitted-af admitted (memory-order release)))
                  (make-staging-batch-rx-receipt (if (fx> admitted 0) 'ok-rehydrated 'ok-deduped)
                    n admitted deduped 0 wire-tot dec-tot slab-ids sids-out bidxs-out))))))))))

;; Batch verify & decode `1..N` raw KWAV frame u8vectors (with optional Plane-A `emmu-slab-arena`).
(def (staging-rx-verify-and-decode-frames-batch!
       (ep : staging-transport-endpoint) (arena : :t) (frames-vec : :vector)
       (frame-offs-opt : :t := #f) (dst-slabs-opt : :t := #f)
       (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)
       (dedup? : :boolean := #t) (chunk-cap : :fixnum := +staging-rx-batch-max-frames+)) => staging-batch-rx-receipt
  (%rx-process-batch!
    ep arena (vector-length frames-vec) 'frames frames-vec frame-offs-opt dst-slabs-opt risk-cap-mnats dedup? chunk-cap))

;; Batch read `1..N` frames by `(offsets-vec, frame-lens-vec)` from live `blind-interconnect-endpoint`
;; (supports zero-alloc caller-owned `out-slabs/out-sids/out-bidxs` slices at `out-base`).
(def (staging-rx-rehydrate-from-endpoint-batch!
       (ep : staging-transport-endpoint) (arena : :t) (offsets-vec : :t) (frame-lens-vec : :t)
       (count-opt : :fixnum := -1) (dst-slabs-opt : :t := #f)
       (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)
       (dedup? : :boolean := #t) (chunk-cap : :fixnum := +staging-rx-batch-max-frames+)
       (out-slabs-opt : :t := #f) (out-sids-opt : :t := #f)
       (out-bidxs-opt : :t := #f) (out-base-opt : :fixnum := 0)) => staging-batch-rx-receipt
  (let* ((raw-n (cond ((s32vector? offsets-vec) (s32vector-length offsets-vec))
                      ((vector? offsets-vec) (vector-length offsets-vec))
                      (else 0)))
         (n     (if (fx>= count-opt 0) (fxmin count-opt raw-n) raw-n)))
    (%rx-process-batch!
      ep arena n 'endpoint offsets-vec frame-lens-vec dst-slabs-opt risk-cap-mnats dedup? chunk-cap
      out-slabs-opt out-sids-opt out-bidxs-opt out-base-opt)))
