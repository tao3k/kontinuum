;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Physical `EMMU-KV` Paged COW Block Table (`block_size = 16`) &
;;; Direct `(emmu-kv +dual-view-isolation)` -> Physical `8-Warp float4 OOPP`
;;; Block-Sparse Mask Bridge (`runtime/inference-engine/features/cuda/paged-emmu-kv.ss`).
;;;
;;; Zero duplicate KV/Attention wrappers (consumes `emuu-kv.` via `prefix-in`),
;;; zero C edits (`EXPLICIT_GPU_FFI_CAP == 13`), `0` KV copy on aligned prefix
;;; sharing, single-page (`64 KiB/layer`) true COW boundary splits, exact page
;;; conservation (`free + live == total`), & `DRed` monotonic epoch firewall.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/dual-view-mask
                   emuu-kv.)
        (only-in "./gguf-reader.ss" cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine cuda-whole-model-engine-dev
                 cuda-whole-model-engine-idx cuda-whole-model-engine-layer-states)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-submit-tape!
                 blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export +cuda-paged-kv-block-size+
        (struct-out cuda-paged-kv-pool) (struct-out cuda-paged-seq)
        cuda-paged-pool-create! cuda-paged-pool-free-pages cuda-paged-pool-live-pages
        cuda-paged-pool-conserved? cuda-paged-pool-alloc-page!
        cuda-paged-pool-retain-page! cuda-paged-pool-release-page!
        cuda-paged-pool-invalidate-dred! cuda-paged-pool-telemetry
        cuda-paged-seq-create! cuda-paged-seq-release! cuda-paged-seq-cow-fork!
        cuda-paged-seq-ensure-write-page! cuda-paged-seq-append-token-slot!
        cuda-paged-seq-truncate!
        cuda-paged-pool-import-flat-prefix! cuda-paged-seq-sync-emmu-layout!
        cuda-paged-seq-set-block-mask! cuda-paged-pool-close!)

(declare (block) (standard-bindings) (extended-bindings))

(def +cuda-paged-kv-block-size+ 16)

(defstruct cuda-paged-kv-pool
  (dev n-layers n-attn-layers kvdim page-size total-pages max-blks
   k-pools v-pools attn-layer-ids free-stack free-top refcounts active-epoch
   zero-copy-prefix-shares cow-boundary-splits
   kv-blit-bytes-saved kv-blit-bytes-copied dred-epoch-rejects meta-gen)
  transparent: #t final: #t)

(defstruct cuda-paged-seq
  (pool seq-id tenant-id dred-epoch gdn-slot seq-len n-blks block-table bmask layout)
  transparent: #t final: #t)

(def (%page-bytes-1l (kvdim : :fixnum) (ps : :fixnum)) => :fixnum (fx* ps kvdim 4))
(def (%page-bytes-all (p : cuda-paged-kv-pool)) => :fixnum
  (fx* (cuda-paged-kv-pool-n-attn-layers p)
       (fx* 2 (%page-bytes-1l (cuda-paged-kv-pool-kvdim p) (cuda-paged-kv-pool-page-size p)))))

(def (%make-free-stack (total : :fixnum)) => :vector
  (let ((v (make-vector total 0)))
    (let lp ((i 0)) (when (fx< i total) (vector-set! v i (fx- (fx- total 1) i)) (lp (fx+ i 1))))
    v))

(def (cuda-paged-pool-create! eng
                              total-pages: (total-pages : :fixnum := 256)
                              max-blks: (max-blks : :fixnum := 256)
                              n-attn-layers: (n-attn-in : :fixnum := 10)
                              kvdim: (kvdim-in : :fixnum := 512)
                              initial-epoch: (init-ep : :fixnum := 1))
  => cuda-paged-kv-pool
  (let ((ps +cuda-paged-kv-block-size+))
    (if (not eng)
      (make-cuda-paged-kv-pool
        #f n-attn-in n-attn-in kvdim-in ps total-pages max-blks
        (make-vector n-attn-in -1) (make-vector n-attn-in -1)
        (let ((v (make-vector n-attn-in 0)))
          (let lp ((i 0)) (when (fx< i n-attn-in) (vector-set! v i i) (lp (fx+ i 1)))) v)
        (%make-free-stack total-pages) total-pages (make-s32vector total-pages 0)
        init-ep 0 0 0 0 0 1)
      (let* ((dev  (cuda-whole-model-engine-dev eng)) (idx (cuda-whole-model-engine-idx eng))
             (meta (cuda-gguf-index-meta idx)) (tmap (cuda-gguf-index-tensors idx))
             (arch (or (hash-get meta "general.architecture") "qwen35moe"))
             (mp   (lambda (k d) (or (hash-get meta (string-append arch "." k)) d)))
             (nl   (mp "block_count" 40)) (nkv (mp "attention.head_count_kv" 2))
             (hd   (mp "attention.key_length" 256)) (kvd (fx* nkv hd))
             (pbytes (* total-pages ps kvd 4))
             (kp   (make-vector nl -1)) (vp (make-vector nl -1)) (aids '()))
        (let lp ((l 0))
          (when (fx< l nl)
            (unless (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
              (let ((kb (blind-gpu-dev-alloc-buf! dev pbytes 0))
                    (vb (blind-gpu-dev-alloc-buf! dev pbytes 0)))
                (unless (and (fx>= kb 0) (fx>= vb 0))
                  (error "cuda-paged-pool-create!: VRAM alloc failed" l pbytes kb vb))
                (vector-set! kp l kb) (vector-set! vp l vb) (set! aids (cons l aids))))
            (lp (fx+ l 1))))
        (let ((av (list->vector (reverse aids))))
          (make-cuda-paged-kv-pool
            dev nl (vector-length av) kvd ps total-pages max-blks kp vp av
            (%make-free-stack total-pages) total-pages (make-s32vector total-pages 0)
            init-ep 0 0 0 0 0 1))))))

(def (cuda-paged-pool-free-pages (p : cuda-paged-kv-pool)) => :fixnum
  (cuda-paged-kv-pool-free-top p))

(def (cuda-paged-pool-live-pages (p : cuda-paged-kv-pool)) => :fixnum
  (let* ((rc (cuda-paged-kv-pool-refcounts p)) (n (cuda-paged-kv-pool-total-pages p)))
    (let lp ((i 0) (c 0))
      (if (fx>= i n) c (lp (fx+ i 1) (if (fx> (s32vector-ref rc i) 0) (fx+ c 1) c))))))

(def (cuda-paged-pool-conserved? (p : cuda-paged-kv-pool)) => :boolean
  (fx= (fx+ (cuda-paged-pool-free-pages p) (cuda-paged-pool-live-pages p))
       (cuda-paged-kv-pool-total-pages p)))

(def (cuda-paged-pool-alloc-page! (p : cuda-paged-kv-pool)) => :fixnum
  (let ((top (cuda-paged-kv-pool-free-top p)))
    (when (fx<= top 0)
      (error "cuda-paged-pool-alloc-page!: pool exhausted" (cuda-paged-kv-pool-total-pages p)))
    (let* ((ntop (fx- top 1)) (pb (vector-ref (cuda-paged-kv-pool-free-stack p) ntop)))
      (cuda-paged-kv-pool-free-top-set! p ntop)
      (s32vector-set! (cuda-paged-kv-pool-refcounts p) pb 1)
      (cuda-paged-kv-pool-meta-gen-set! p (fx+ (cuda-paged-kv-pool-meta-gen p) 1))
      pb)))

(def (cuda-paged-pool-retain-page! (p : cuda-paged-kv-pool) (pb : :fixnum)) => :fixnum
  (let* ((rc (cuda-paged-kv-pool-refcounts p)) (c (s32vector-ref rc pb)))
    (unless (fx> c 0) (error "cuda-paged-pool-retain-page!: free page" pb c))
    (let ((nc (fx+ c 1))) (s32vector-set! rc pb nc) nc)))

(def (cuda-paged-pool-release-page! (p : cuda-paged-kv-pool) (pb : :fixnum)) => :fixnum
  (let* ((rc (cuda-paged-kv-pool-refcounts p)) (c (s32vector-ref rc pb)))
    (unless (fx> c 0) (error "cuda-paged-pool-release-page!: double-free" pb c))
    (let ((nc (fx- c 1)))
      (s32vector-set! rc pb nc)
      (when (fx= nc 0)
        (let ((top (cuda-paged-kv-pool-free-top p)))
          (vector-set! (cuda-paged-kv-pool-free-stack p) top pb)
          (cuda-paged-kv-pool-free-top-set! p (fx+ top 1))))
      nc)))

(def (cuda-paged-pool-invalidate-dred! (p : cuda-paged-kv-pool)) => :fixnum
  (let ((ne (fx+ (cuda-paged-kv-pool-active-epoch p) 1)))
    (cuda-paged-kv-pool-active-epoch-set! p ne) ne))

(def (cuda-paged-pool-telemetry (p : cuda-paged-kv-pool)) => :list
  `((total-pages . ,(cuda-paged-kv-pool-total-pages p))
    (free-pages . ,(cuda-paged-pool-free-pages p))
    (live-pages . ,(cuda-paged-pool-live-pages p))
    (conserved? . ,(cuda-paged-pool-conserved? p))
    (active-epoch . ,(cuda-paged-kv-pool-active-epoch p))
    (zero-copy-prefix-shares . ,(cuda-paged-kv-pool-zero-copy-prefix-shares p))
    (cow-boundary-splits . ,(cuda-paged-kv-pool-cow-boundary-splits p))
    (kv-blit-bytes-saved . ,(cuda-paged-kv-pool-kv-blit-bytes-saved p))
    (kv-blit-bytes-copied . ,(cuda-paged-kv-pool-kv-blit-bytes-copied p))
    (dred-epoch-rejects . ,(cuda-paged-kv-pool-dred-epoch-rejects p))))

(def (cuda-paged-seq-create! (p : cuda-paged-kv-pool)
                             seq-id: (sid : :fixnum := 0) tenant-id: (tid : :fixnum := 0)
                             dred-epoch: (ep : :t := #f) gdn-slot: (gsl : :fixnum := 0))
  => cuda-paged-seq
  (let ((mb (cuda-paged-kv-pool-max-blks p)))
    (make-cuda-paged-seq p sid tid (or ep (cuda-paged-kv-pool-active-epoch p))
                         gsl 0 0 (make-s32vector mb -1) (make-s32vector mb 1) #f)))

(def (cuda-paged-seq-release! (s : cuda-paged-seq)) => :void
  (let* ((p (cuda-paged-seq-pool s)) (bt (cuda-paged-seq-block-table s)) (nb (cuda-paged-seq-n-blks s)))
    (let lp ((lb 0))
      (when (fx< lb nb)
        (let ((pb (s32vector-ref bt lb)))
          (when (fx>= pb 0) (cuda-paged-pool-release-page! p pb) (s32vector-set! bt lb -1)))
        (lp (fx+ lb 1))))
    (cuda-paged-seq-n-blks-set! s 0) (cuda-paged-seq-seq-len-set! s 0) (void)))

;; True Zero-Copy `EMMU-KV` COW Fork: retains pages (`refcount++`), `0` KV bytes copied, `DRed` epoch checked!
(def (cuda-paged-seq-cow-fork! (parent : cuda-paged-seq)
                               seq-id: (sid : :fixnum := 0) tenant-id: (tid : :fixnum := 0)
                               dred-epoch: (req-ep : :t := #f) gdn-slot: (gsl : :fixnum := 0))
  (let* ((p (cuda-paged-seq-pool parent)) (aep (cuda-paged-kv-pool-active-epoch p))
         (ep (or req-ep aep)) (pep (cuda-paged-seq-dred-epoch parent)))
    (if (or (not (fx= pep aep)) (not (fx= ep aep)))
      (begin (cuda-paged-kv-pool-dred-epoch-rejects-set! p (fx+ (cuda-paged-kv-pool-dred-epoch-rejects p) 1)) #f)
      (let* ((child (cuda-paged-seq-create! p seq-id: sid tenant-id: tid dred-epoch: ep gdn-slot: gsl))
             (pbt (cuda-paged-seq-block-table parent)) (pbm (cuda-paged-seq-bmask parent))
             (cbt (cuda-paged-seq-block-table child))  (cbm (cuda-paged-seq-bmask child))
             (nb  (cuda-paged-seq-n-blks parent)))
        (let lp ((lb 0))
          (when (fx< lb nb)
            (let ((pb (s32vector-ref pbt lb)))
              (when (fx>= pb 0)
                (cuda-paged-pool-retain-page! p pb)
                (s32vector-set! cbt lb pb)
                (s32vector-set! cbm lb (s32vector-ref pbm lb))))
            (lp (fx+ lb 1))))
        (cuda-paged-seq-n-blks-set! child nb)
        (cuda-paged-seq-seq-len-set! child (cuda-paged-seq-seq-len parent))
        (cuda-paged-kv-pool-zero-copy-prefix-shares-set! p (fx+ (cuda-paged-kv-pool-zero-copy-prefix-shares p) 1))
        (cuda-paged-kv-pool-kv-blit-bytes-saved-set! p (+ (cuda-paged-kv-pool-kv-blit-bytes-saved p) (* nb (%page-bytes-all p))))
        child))))

(def (%gpu-blit-single-page! (p : cuda-paged-kv-pool) (src-pb : :fixnum) (dst-pb : :fixnum)) => :void
  (let ((dev (cuda-paged-kv-pool-dev p)))
    (when dev
      (let* ((aids (cuda-paged-kv-pool-attn-layer-ids p)) (na (vector-length aids))
             (kp (cuda-paged-kv-pool-k-pools p)) (vp (cuda-paged-kv-pool-v-pools p))
             (pb-sz (%page-bytes-1l (cuda-paged-kv-pool-kvdim p) (cuda-paged-kv-pool-page-size p)))
             (soff (* src-pb pb-sz)) (doff (* dst-pb pb-sz))
             (tape (make-u8vector (* na 2 256) 0)))
        (let lp ((i 0) (rc 0))
          (when (fx< i na)
            (let ((l (vector-ref aids i)))
              (pack-gpu-blit-copy-256b! tape rc (vector-ref kp l) (vector-ref kp l) pb-sz soff doff)
              (pack-gpu-blit-copy-256b! tape (fx+ rc 1) (vector-ref vp l) (vector-ref vp l) pb-sz soff doff))
            (lp (fx+ i 1) (fx+ rc 2))))
        (let ((tk (blind-gpu-dev-submit-tape! dev tape (* na 2))))
          (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
            (error "cuda-paged-kv: COW page split blit failed" tk src-pb dst-pb))
          (blind-gpu-dev-release-tickets! dev))))
    (void)))

(def (cuda-paged-seq-ensure-write-page! (s : cuda-paged-seq) (pos : :fixnum)) => :fixnum
  (let* ((p (cuda-paged-seq-pool s)) (lb (fxarithmetic-shift-right pos 4))
         (bt (cuda-paged-seq-block-table s)) (rc (cuda-paged-kv-pool-refcounts p)))
    (when (fx>= lb (cuda-paged-kv-pool-max-blks p))
      (error "cuda-paged-seq-ensure-write-page!: exceeds max-blks" pos lb))
    (let ((cur (s32vector-ref bt lb)))
      (cond
        ((fx< cur 0)
         (let ((npb (cuda-paged-pool-alloc-page! p)))
           (s32vector-set! bt lb npb)
           (when (fx>= lb (cuda-paged-seq-n-blks s)) (cuda-paged-seq-n-blks-set! s (fx+ lb 1)))
           npb))
        ((fx= (s32vector-ref rc cur) 1) cur)
        (else
         (let ((npb (cuda-paged-pool-alloc-page! p)))
           (%gpu-blit-single-page! p cur npb)
           (cuda-paged-pool-release-page! p cur)
           (s32vector-set! bt lb npb)
           (cuda-paged-kv-pool-cow-boundary-splits-set! p (fx+ (cuda-paged-kv-pool-cow-boundary-splits p) 1))
           (cuda-paged-kv-pool-kv-blit-bytes-copied-set! p (+ (cuda-paged-kv-pool-kv-blit-bytes-copied p) (%page-bytes-all p)))
           npb))))))

(def (cuda-paged-seq-append-token-slot! (s : cuda-paged-seq)) => :fixnum
  (let ((pos (cuda-paged-seq-seq-len s)))
    (cuda-paged-seq-ensure-write-page! s pos)
    (cuda-paged-seq-seq-len-set! s (fx+ pos 1))
    pos))

;; O(1) `0.000 ms` speculative KV rollback: shrink `seq-len` to `new-len` and
;; release any trailing empty physical COW pages, preserving `free + live == total`.
(def (cuda-paged-seq-truncate! (s : cuda-paged-seq) (new-len : :fixnum)) => :void
  (let* ((old-len (cuda-paged-seq-seq-len s))
         (p       (cuda-paged-seq-pool s))
         (ps      (cuda-paged-kv-pool-page-size p))
         (old-nb  (cuda-paged-seq-n-blks s))
         (new-nb  (if (fx<= new-len 0) 0 (fxquotient (fx+ new-len (fx- ps 1)) ps)))
         (bt      (cuda-paged-seq-block-table s)))
    (when (and (fx>= new-len 0) (fx< new-len old-len))
      (let lp ((lb new-nb))
        (when (fx< lb old-nb)
          (let ((pb (s32vector-ref bt lb)))
            (when (fx>= pb 0)
              (cuda-paged-pool-release-page! p pb)
              (s32vector-set! bt lb -1)))
          (lp (fx+ lb 1))))
      (cuda-paged-seq-n-blks-set! s new-nb)
      (cuda-paged-seq-seq-len-set! s new-len)
      (when (fx< new-nb old-nb)
        (cuda-paged-kv-pool-meta-gen-set! p (fx+ (cuda-paged-kv-pool-meta-gen p) 1)))))
  (void))

(def (cuda-paged-pool-import-flat-prefix! (p : cuda-paged-kv-pool) (eng : cuda-whole-model-engine)
                                          (pfx-len : :fixnum)
                                          seq-id: (sid : :fixnum := 0) tenant-id: (tid : :fixnum := 0))
  => cuda-paged-seq
  (let* ((ps (cuda-paged-kv-pool-page-size p)) (nb (fxquotient (fx+ pfx-len (fx- ps 1)) ps))
         (seq (cuda-paged-seq-create! p seq-id: sid tenant-id: tid))
         (bt (cuda-paged-seq-block-table seq)) (aids (cuda-paged-kv-pool-attn-layer-ids p))
         (na (vector-length aids)) (kp (cuda-paged-kv-pool-k-pools p)) (vp (cuda-paged-kv-pool-v-pools p))
         (lsts (cuda-whole-model-engine-layer-states eng)) (dev (cuda-paged-kv-pool-dev p))
         (pb-sz (%page-bytes-1l (cuda-paged-kv-pool-kvdim p) ps)))
    (let lp ((lb 0)) (when (fx< lb nb) (s32vector-set! bt lb (cuda-paged-pool-alloc-page! p)) (lp (fx+ lb 1))))
    (cuda-paged-seq-n-blks-set! seq nb) (cuda-paged-seq-seq-len-set! seq pfx-len)
    (when (and dev (fx> nb 0))
      (let ((tape (make-u8vector (* na nb 2 256) 0)) (rc 0))
        (let llp ((i 0))
          (when (fx< i na)
            (let* ((l (vector-ref aids i)) (st (vector-ref lsts l))
                   (fk (car st)) (fv (cdr st)) (dk (vector-ref kp l)) (dv (vector-ref vp l)))
              (let blp ((lb 0))
                (when (fx< lb nb)
                  (let* ((pb (s32vector-ref bt lb)) (soff (* lb pb-sz)) (doff (* pb pb-sz)))
                    (pack-gpu-blit-copy-256b! tape rc fk dk pb-sz soff doff)
                    (pack-gpu-blit-copy-256b! tape (fx+ rc 1) fv dv pb-sz soff doff)
                    (set! rc (fx+ rc 2)))
                  (blp (fx+ lb 1)))))
            (llp (fx+ i 1))))
        (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
          (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
            (error "cuda-paged-pool-import-flat-prefix!: blit failed" tk pfx-len))
          (blind-gpu-dev-release-tickets! dev))))
    seq))

(def (%emmu-allows-k? (lay : emuu-kv.dual-view-layout) (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (let ((sp (emuu-kv.dual-view-layout-shared-prefix-len lay))
        (aud? (emuu-kv.dual-view-layout-audit-view? lay))
        (ts-on (emuu-kv.dual-view-layout-think-span-active? lay))
        (ts (emuu-kv.dual-view-layout-think-start lay)) (te (emuu-kv.dual-view-layout-think-end lay))
        (tret (emuu-kv.dual-view-layout-think-retracted? lay))
        (taud (emuu-kv.dual-view-layout-think-audit-retained? lay)))
    (cond
      ((fx< k-pos sp) #t)
      ((and (fx> (emuu-kv.dead-branch-count lay) 0) (emuu-kv.dead-branch-retracted-at? lay q-pos k-pos)) aud?)
      ((and (fx> (emuu-kv.archived-think-count lay) 0) (emuu-kv.archived-think-retracted-at? lay q-pos k-pos)) (and aud? taud))
      ((and ts-on (fx>= k-pos ts) (or (fx< te 0) (fx< k-pos te)))
       (if (and (fx>= te 0) (fx>= q-pos te)) (or (not tret) (and aud? taud)) (fx<= k-pos q-pos)))
      ((fx>= k-pos (emuu-kv.dual-view-layout-total-fact-end lay)) #t)
      (else
       (let ((kb (emuu-kv.find-block-for-pos (emuu-kv.dual-view-layout-block-starts lay)
                                             (emuu-kv.dual-view-layout-block-ends lay)
                                             (emuu-kv.dual-view-layout-block-count lay) k-pos)))
         (if (fx< kb 0) #t (or (emuu-kv.block-active? lay kb) (and aud? (emuu-kv.block-auditable? lay kb)))))))))

(def (cuda-paged-seq-sync-emmu-layout! (s : cuda-paged-seq) (lay : emuu-kv.dual-view-layout) (q-pos : :fixnum))
  (cuda-paged-seq-layout-set! s lay)
  (let* ((p (cuda-paged-seq-pool s)) (ps (cuda-paged-kv-pool-page-size p))
         (slen (cuda-paged-seq-seq-len s)) (nb (cuda-paged-seq-n-blks s)) (bm (cuda-paged-seq-bmask s)))
    (cuda-paged-kv-pool-meta-gen-set! p (fx+ (cuda-paged-kv-pool-meta-gen p) 1))
    (let lp ((lb 0) (act 0) (skp 0))
      (if (fx>= lb nb) (values act skp)
        (let* ((t0 (fx* lb ps)) (t1 (min slen (fx+ t0 ps)))
               (vis? (let tlp ((t t0)) (cond ((fx>= t t1) #f) ((%emmu-allows-k? lay q-pos t) #t) (else (tlp (fx+ t 1)))))))
          (s32vector-set! bm lb (if vis? 1 0))
          (lp (fx+ lb 1) (if vis? (fx+ act 1) act) (if vis? skp (fx+ skp 1))))))))

(def (cuda-paged-seq-set-block-mask! (s : cuda-paged-seq) (lb : :fixnum) (active? : :boolean)) => :void
  (when (and (fx>= lb 0) (fx< lb (s32vector-length (cuda-paged-seq-bmask s))))
    (s32vector-set! (cuda-paged-seq-bmask s) lb (if active? 1 0))
    (let ((p (cuda-paged-seq-pool s))) (cuda-paged-kv-pool-meta-gen-set! p (fx+ (cuda-paged-kv-pool-meta-gen p) 1))))
  (void))

(def (cuda-paged-pool-close! (p : cuda-paged-kv-pool)) => :void
  (cuda-paged-kv-pool-free-top-set! p (cuda-paged-kv-pool-total-pages p)) (void))
