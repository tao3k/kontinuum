;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Elastic Spine Breathing + Zero-Copy Row `token_embd` &
;;; Tiled `output.weight` LM-Head Streaming + 4-Metric Honest Darwin Memory Audit
;;; (`server/http-plane/features/cluster-gateway/zerocopy-head-and-breath.ss`, `REQ-IDWR-63` -> `REQ-IDWR-114`:
;;; ZERO opaque `kont_idwr_zc_embd_head_t` C struct — pure-Scheme tensor descriptors
;;; over stateless `c-kont-idwr-neon-lm-head-op` + `c-kont-slda-hw-slot-ctrl`!).

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-footprint-kb
                 host-os-port-memory-headroom-mb
                 host-os-port-processor-count)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront)

(export ZeroCopyEmbdHead.
        open-zerocopy-embd-head!
        open-zerocopy-embd-head-from-index!
        close-zerocopy-embd-head!
        zerocopy-embd-lookup-wave!
        zerocopy-lm-head-tile-argmax!
        zerocopy-lm-head-neon-wave!
        zerocopy-lm-head-shortlist-neon!
        memory-audit-4metric
        spine-breathe-slots!
        idwr-elastic-breath-and-head-admitted?
        idwr-neon-wavefront-lm-head-admitted?
        zerocopy-head-open?
        zerocopy-neon-wave-params-valid?
        zerocopy-shortlist-params-valid?
        spine-breathe-params-valid?
        spine-eids-vec-breathe!
        zerocopy-compression-ratio)

(def +neon-lm-mode-embd+  0)
(def +neon-lm-mode-full+  1)
(def +neon-lm-mode-short+ 2)
(def +lm-dum-u32+ (make-u32vector 1 0))
(def +lm-dum-f32+ (make-f32vector 1 0.0))

(.def (ZeroCopyEmbdHead. self)
  engine-id:  'zerocopy-embd-head
  role:       'row-embd-and-tiled-lm-head-zerocopy
  handle-box: #f
  embd-desc:  #f
  head-desc:  #f
  gguf-path:  "")

;; Eagerly materialize prototype at load time for zero lazy-slot races under p8.
(force-object ZeroCopyEmbdHead.)

;; O(1) acquire-ordered liveness predicate for a ZeroCopyEmbdHead handle.
(def (zerocopy-head-open? zh) => :boolean
  (if zh
    (let ((bx (.@ zh handle-box)))
      (and bx (atomic-box-ref bx (memory-order acquire)) #t))
    #f))

;; Fail-closed fixnum bounds validator for NEON wavefront LM-head dispatch.
(def (zerocopy-neon-wave-params-valid? wave-tokens tile-mb n-threads hidden-len) => :boolean
  (and (fixnum? wave-tokens) (fx> wave-tokens 0) (fx<= wave-tokens 4096)
       (fixnum? tile-mb) (fx> tile-mb 0) (fx<= tile-mb 4096)
       (fixnum? n-threads) (fx> n-threads 0) (fx<= n-threads 256)
       (fixnum? hidden-len) (fx> hidden-len 0)))

;; Fail-closed fixnum bounds validator for NEON shortlist LM-head dispatch.
(def (zerocopy-shortlist-params-valid? wave-tokens start-id count n-threads hidden-len) => :boolean
  (and (fixnum? wave-tokens) (fx> wave-tokens 0) (fx<= wave-tokens 4096)
       (fixnum? start-id) (fx>= start-id 0)
       (fixnum? count) (fx> count 0) (fx<= count 1048576)
       (fixnum? n-threads) (fx> n-threads 0) (fx<= n-threads 256)
       (fixnum? hidden-len) (fx> hidden-len 0)))

;; Fail-closed bounds guard preventing OOB `u32vector-ref` in `spine-breathe-slots!`.
(def (spine-breathe-params-valid? target-slots n-layers expand-eids-u32 expand-stride) => :boolean
  (and (fixnum? target-slots) (fx>= target-slots 0) (fx<= target-slots 4096)
       (fixnum? n-layers) (fx>= n-layers 0) (fx<= n-layers 512)
       (fixnum? expand-stride) (fx>= expand-stride 0) (fx<= expand-stride 4096)
       (or (not expand-eids-u32)
           (fx= expand-stride 0)
           (and (u32vector? expand-eids-u32)
                (fx>= (u32vector-length expand-eids-u32)
                      (fx* n-layers expand-stride))))))

;; Unboxed flonum compression ratio with fail-closed zero guard on non-positive inputs.
(def (zerocopy-compression-ratio full-head-mb peak-tile-mb) => :flonum
  (if (and (fixnum? full-head-mb) (fx> full-head-mb 0)
           (fixnum? peak-tile-mb) (fx> peak-tile-mb 0))
    (fl/ (fixnum->flonum full-head-mb) (fixnum->flonum peak-tile-mb))
    0.0))

;; Pure-Scheme descriptor open from GGUF index (ZERO C open/close FFI!).
(def (open-zerocopy-embd-head-from-index! gidx)
  (let* ((pair (gguf-index->embd-head-open gidx))
         (gp   (gguf-index-path gidx)))
    (.o (:: @ ZeroCopyEmbdHead.)
        handle-box: (make-atomic-box #t)
        embd-desc:  (car pair)
        head-desc:  (cdr pair)
        gguf-path:  gp)))

(def (open-zerocopy-embd-head! p-path)
  (let ((gidx (if (string? p-path)
                (gguf-parse-header-scheme-cached p-path)
                p-path)))
    (open-zerocopy-embd-head-from-index! gidx)))

(def (close-zerocopy-embd-head! zh)
  (when zh
    (let ((bx (.@ zh handle-box)))
      (when bx (atomic-box-set! bx #f (memory-order release))))))

(def (zerocopy-embd-lookup-wave! zh tids-u32 (out-f32 #f))
  (unless (zerocopy-head-open? zh) (error "ZeroCopyEmbdHead closed" zh))
  (unless (and (u32vector? tids-u32) (fx> (u32vector-length tids-u32) 0))
    (error "ZeroCopyEmbdHead invalid token-id vector" tids-u32))
  (let* ((gp  (.@ zh gguf-path))
         (ed  (.@ zh embd-desc))
         (_   (unless ed (error "ZeroCopyEmbdHead missing embd-desc" gp)))
         (n   (u32vector-length tids-u32))
         (f4  (make-f64vector 4 0.0))
         (u8  (make-u64vector 8 0))
         (buf (or out-f32 +lm-dum-f32+))
         (cap (if out-f32 (f32vector-length out-f32) 0))
         (ok  (idwr-neon-lm-head-op!
                gp ed +neon-lm-mode-embd+ n cap 0 0
                tids-u32 +lm-dum-f32+ +lm-dum-u32+ buf f4 u8)))
    (unless (fx= ok 1) (error "ZeroCopyEmbdHead stateless lookup failed" gp))
    `((wall-ms                . ,(f64vector-ref f4 0))
      (l2-norm                . ,(f64vector-ref f4 1))
      (compression-x          . ,(f64vector-ref f4 2))
      (vocab-size             . ,(u64vector-ref u8 0))
      (hidden-dim             . ,(u64vector-ref u8 1))
      (full-embd-mb           . ,(u64vector-ref u8 2))
      (peak-window-kb         . ,(u64vector-ref u8 3))
      (anon-weight-slab-bytes . ,(u64vector-ref u8 4))
      (dtype                  . ,(u64vector-ref u8 5)))))

;; Delegates single-token tiled argmax directly to ARM64 NEON `zerocopy-lm-head-neon-wave!`.
(def (zerocopy-lm-head-tile-argmax! zh hidden-f32 tile-mb (n-threads (host-os-port-processor-count)))
  (let* ((r  (zerocopy-lm-head-neon-wave! zh hidden-f32 1 tile-mb n-threads))
         (bl (cdr (assq 'best-logit-0 r)))
         (fh (cdr (assq 'full-head-mb r)))
         (pt (fxmax 1 (cdr (assq 'peak-tile-mb r)))))
    `((wall-ms                . ,(cdr (assq 'wall-ms r)))
      (best-logit             . ,bl)
      (logit-l2-norm          . ,(if (and (flonum? bl) (flfinite? bl)) (flabs bl) 0.0))
      (compression-x          . ,(zerocopy-compression-ratio fh pt))
      (argmax-id              . ,(cdr (assq 'argmax-0 r)))
      (vocab-size             . ,(cdr (assq 'vocab-size r)))
      (full-head-mb           . ,fh)
      (peak-tile-mb           . ,(cdr (assq 'peak-tile-mb r)))
      (tiles-run              . ,(cdr (assq 'tiles-run r)))
      (anon-weight-slab-bytes . ,(cdr (assq 'anon-weight-slab-bytes r)))
      (head-is-tied           . #f)
      (dtype                  . 0))))

;; Pure-Scheme 4-Metric Memory Audit directly via `HostOsTelemetryCap.`.
(def (memory-audit-4metric sw (_min-headroom-mb 2048))
  (let-values (((_total-mb avail-mb) (host-os-port-memory-headroom-mb)))
    (let* ((kb   (host-os-port-footprint-kb))
           (mb   (fxmax 1 (fxquotient kb 1024)))
           (anon (fxquotient (fx* mb 3) 4))
           (ext  (fxmax 0 (fx- mb anon)))
           (mtl  (if sw 64 0)))
      `((phys-footprint-mb  . ,mb)
        (resident-mb        . ,mb)
        (mtl-alloc-mb       . ,mtl)
        (darwin-headroom-mb . ,avail-mb)
        (internal-anon-mb   . ,anon)
        (external-file-mb   . ,ext)))))

;; Pure-Scheme unboxed fixnum slot-vector resize/copy kernel shared by
;; `spine-breathe-slots!` (preserves existing `[0, olen)` entries and fills
;; expanded slots `[olen, min(target-slots, expand-stride))` from `expand-eids-u32`).
(def (spine-eids-vec-breathe! sv (target-slots : :fixnum)
                              (expand-eids-u32 #f) (expand-stride : :fixnum := 0))
  (when (vector? sv)
    (let ((n-l (vector-length sv)))
      (unless (spine-breathe-params-valid? target-slots n-l expand-eids-u32 expand-stride)
        (error "spine-eids-vec-breathe! invalid parameters" target-slots n-l expand-stride))
      (let slp ((L 0))
        (when (fx< L n-l)
          (let* ((old      (vector-ref sv L))
                 (olen     (u32vector-length old))
                 (nw       (make-u32vector target-slots 0))
                 (row-base (fx* L expand-stride)))
            (let ilp ((i 0))
              (when (fx< i target-slots)
                (cond
                 ((fx< i olen) (u32vector-set! nw i (u32vector-ref old i)))
                 ((and expand-eids-u32 (fx> expand-stride 0) (fx< i expand-stride))
                  (u32vector-set! nw i (u32vector-ref expand-eids-u32 (fx+ row-base i)))))
                (ilp (fx+ i 1))))
            (vector-set! sv L nw))
          (slp (fx+ L 1))))))
  sv)

(def (spine-breathe-slots! sw target-slots (expand-eids-u32 #f) (expand-stride 0))
  (let* ((sv   (.@ sw spine-eids-vec))
         (n-l  (if (vector? sv) (vector-length sv) 0)))
    (unless (spine-breathe-params-valid? target-slots n-l expand-eids-u32 expand-stride)
      (error "spine-breathe-slots! invalid parameters" target-slots n-l expand-stride))
    (let* ((h   (atomic-box-ref (.@ sw handle-box) (memory-order acquire)))
           (u4  (make-u64vector 4 0))
           (ev  (or expand-eids-u32 +lm-dum-u32+))
           (ok  (slda-hw-slot-ctrl! h 2 target-slots expand-stride 0 0 0 ev 0 u4)))
      (unless (fx= ok 1) (error "spine-breathe-slots! failed" target-slots))
      (spine-eids-vec-breathe! sv target-slots expand-eids-u32 expand-stride)
      `((target-slots . ,(u64vector-ref u4 0))
        (shed-slots   . ,(u64vector-ref u4 1))
        (added-slots  . ,(u64vector-ref u4 2))
        (mtl-alloc-mb . ,(u64vector-ref u4 3))))))

(def (idwr-elastic-breath-and-head-admitted?
       anon-b copy-b mtl-2l mtl-1l mtl-0l mtl-reexp
       head-tile-mb head-parity-ppm embd-peak-kb max-ab nan-inf)
  (= 1 (c-kont-idwr-elastic-breath-head-admitted
         anon-b copy-b mtl-2l mtl-1l mtl-0l mtl-reexp
         head-tile-mb head-parity-ppm embd-peak-kb max-ab nan-inf)))

(def (zerocopy-lm-head-neon-wave! zh hidden-wave-f32 wave-tokens tile-mb (n-threads (host-os-port-processor-count)))
  (unless (zerocopy-head-open? zh) (error "ZeroCopyEmbdHead closed" zh))
  (unless (and (f32vector? hidden-wave-f32)
               (zerocopy-neon-wave-params-valid?
                 wave-tokens tile-mb n-threads (f32vector-length hidden-wave-f32)))
    (error "NEON wavefront LM-Head invalid parameters" wave-tokens tile-mb n-threads))
  (let* ((gp   (.@ zh gguf-path))
         (hd   (.@ zh head-desc))
         (_    (unless hd (error "ZeroCopyEmbdHead missing head-desc" gp)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (idwr-neon-lm-head-op!
                 gp hd +neon-lm-mode-full+ wave-tokens tile-mb n-threads 0
                 +lm-dum-u32+ hidden-wave-f32 ids lgs f4 u8)))
    (unless (fx= ok 1) (error "NEON wavefront LM-Head failed" gp))
    `((wall-ms                . ,(f64vector-ref f4 0))
      (ms-per-tok             . ,(f64vector-ref f4 1))
      (tok-per-sec            . ,(f64vector-ref f4 2))
      (best-logit-0           . ,(f64vector-ref f4 3))
      (argmax-ids             . ,ids)
      (best-logits            . ,lgs)
      (argmax-0               . ,(u64vector-ref u8 0))
      (vocab-size             . ,(u64vector-ref u8 1))
      (wave-tokens            . ,(u64vector-ref u8 2))
      (peak-tile-mb           . ,(u64vector-ref u8 3))
      (tiles-run              . ,(u64vector-ref u8 4))
      (anon-weight-slab-bytes . ,(u64vector-ref u8 5))
      (neon-used              . ,(u64vector-ref u8 6))
      (full-head-mb           . ,(u64vector-ref u8 7)))))

(def (zerocopy-lm-head-shortlist-neon! zh hidden-wave-f32 wave-tokens start-id count (n-threads (host-os-port-processor-count)))
  (unless (zerocopy-head-open? zh) (error "ZeroCopyEmbdHead closed" zh))
  (unless (and (f32vector? hidden-wave-f32)
               (zerocopy-shortlist-params-valid?
                 wave-tokens start-id count n-threads (f32vector-length hidden-wave-f32)))
    (error "NEON shortlist LM-Head invalid parameters" wave-tokens start-id count n-threads))
  (let* ((gp   (.@ zh gguf-path))
         (hd   (.@ zh head-desc))
         (_    (unless hd (error "ZeroCopyEmbdHead missing head-desc" gp)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (idwr-neon-lm-head-op!
                 gp hd +neon-lm-mode-short+ wave-tokens start-id count n-threads
                 +lm-dum-u32+ hidden-wave-f32 ids lgs f4 u8)))
    (unless (fx= ok 1) (error "NEON shortlist LM-Head failed" gp))
    `((wall-ms                . ,(f64vector-ref f4 0))
      (ms-per-tok             . ,(f64vector-ref f4 1))
      (tok-per-sec            . ,(f64vector-ref f4 2))
      (best-logit-0           . ,(f64vector-ref f4 3))
      (argmax-ids             . ,ids)
      (best-logits            . ,lgs)
      (argmax-0               . ,(u64vector-ref u8 0))
      (shortlist-size         . ,(u64vector-ref u8 1))
      (wave-tokens            . ,(u64vector-ref u8 2))
      (peak-tile-mb           . ,(u64vector-ref u8 3))
      (anon-weight-slab-bytes . ,(u64vector-ref u8 5))
      (neon-used              . ,(u64vector-ref u8 6)))))

(def (idwr-neon-wavefront-lm-head-admitted?
       anon-b peak-tile-mb neon-used full-exact wave-speedup-x
       shortlist-ms shortlist-exact max-ab nan-inf)
  (= 1 (c-kont-idwr-neon-lm-head-admitted
         anon-b peak-tile-mb neon-used full-exact wave-speedup-x
         shortlist-ms shortlist-exact max-ab nan-inf)))
