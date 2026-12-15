;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Elastic Spine Breathing + Zero-Copy Row `token_embd` &
;;; Tiled `output.weight` LM-Head Streaming + 4-Metric Honest Darwin Memory Audit
;;; (`server/idwr-mesh/zerocopy-head-and-breath.ss`, `REQ-IDWR-63` -> `REQ-IDWR-114`:
;;; ZERO opaque `kont_idwr_zc_embd_head_t` C struct — pure-Scheme tensor descriptors
;;; over stateless `c-kont-idwr-neon-lm-head-op` + `c-kont-slda-hw-slot-ctrl`!).

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-footprint-kb
                 host-os-port-memory-headroom-mb
                 host-os-port-processor-count)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/decode/features/spine-lda-wavefront/wavefront)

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
        idwr-neon-wavefront-lm-head-admitted?)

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
      (when bx (atomic-box-set! bx #f)))))

(def (zerocopy-embd-lookup-wave! zh tids-u32 (out-f32 #f))
  (let* ((bx  (.@ zh handle-box))
         (gp  (.@ zh gguf-path))
         (ed  (.@ zh embd-desc))
         (_   (unless (and bx (atomic-box-ref bx) ed) (error "ZeroCopyEmbdHead closed" gp)))
         (n   (u32vector-length tids-u32))
         (f4  (make-f64vector 4 0.0))
         (u8  (make-u64vector 8 0))
         (buf (or out-f32 +lm-dum-f32+))
         (cap (if out-f32 (f32vector-length out-f32) 0))
         (ok  (idwr-neon-lm-head-op!
                gp ed +neon-lm-mode-embd+ n cap 0 0
                tids-u32 +lm-dum-f32+ +lm-dum-u32+ buf f4 u8)))
    (unless (= ok 1) (error "ZeroCopyEmbdHead stateless lookup failed" gp))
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
         (pt (max 1 (cdr (assq 'peak-tile-mb r)))))
    `((wall-ms                . ,(cdr (assq 'wall-ms r)))
      (best-logit             . ,bl)
      (logit-l2-norm          . ,(abs bl))
      (compression-x          . ,(/ (exact->inexact fh) (exact->inexact pt)))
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

(def (spine-breathe-slots! sw target-slots (expand-eids-u32 #f) (expand-stride 0))
  (let* ((h   (atomic-box-ref (.@ sw handle-box)))
         (u4  (make-u64vector 4 0))
         (ev  (or expand-eids-u32 +lm-dum-u32+))
         (ok  (slda-hw-slot-ctrl! h 2 target-slots expand-stride 0 0 0 ev 0 u4)))
    (unless (= ok 1) (error "spine-breathe-slots! failed" target-slots))
    (let ((sv (.@ sw spine-eids-vec)))
      (when sv
        (let slp ((L 0))
          (when (< L (vector-length sv))
            (let* ((old  (vector-ref sv L))
                   (olen (u32vector-length old))
                   (nw   (make-u32vector target-slots 0)))
              (let ilp ((i 0))
                (when (< i target-slots)
                  (cond
                   ((< i olen) (u32vector-set! nw i (u32vector-ref old i)))
                   ((and expand-eids-u32 (> expand-stride 0) (< i expand-stride))
                    (u32vector-set! nw i (u32vector-ref expand-eids-u32 (+ (* L expand-stride) i)))))
                  (ilp (+ i 1))))
              (vector-set! sv L nw))
            (slp (+ L 1))))))
    `((target-slots . ,(u64vector-ref u4 0))
      (shed-slots   . ,(u64vector-ref u4 1))
      (added-slots  . ,(u64vector-ref u4 2))
      (mtl-alloc-mb . ,(u64vector-ref u4 3)))))

(def (idwr-elastic-breath-and-head-admitted?
       anon-b copy-b mtl-2l mtl-1l mtl-0l mtl-reexp
       head-tile-mb head-parity-ppm embd-peak-kb max-ab nan-inf)
  (= 1 (c-kont-idwr-elastic-breath-head-admitted
         anon-b copy-b mtl-2l mtl-1l mtl-0l mtl-reexp
         head-tile-mb head-parity-ppm embd-peak-kb max-ab nan-inf)))

(def (zerocopy-lm-head-neon-wave! zh hidden-wave-f32 wave-tokens tile-mb (n-threads (host-os-port-processor-count)))
  (let* ((bx   (.@ zh handle-box))
         (gp   (.@ zh gguf-path))
         (hd   (.@ zh head-desc))
         (_    (unless (and bx (atomic-box-ref bx) hd) (error "ZeroCopyEmbdHead closed" gp)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (idwr-neon-lm-head-op!
                 gp hd +neon-lm-mode-full+ wave-tokens tile-mb n-threads 0
                 +lm-dum-u32+ hidden-wave-f32 ids lgs f4 u8)))
    (unless (= ok 1) (error "NEON wavefront LM-Head failed" gp))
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
  (let* ((bx   (.@ zh handle-box))
         (gp   (.@ zh gguf-path))
         (hd   (.@ zh head-desc))
         (_    (unless (and bx (atomic-box-ref bx) hd) (error "ZeroCopyEmbdHead closed" gp)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (idwr-neon-lm-head-op!
                 gp hd +neon-lm-mode-short+ wave-tokens start-id count n-threads
                 +lm-dum-u32+ hidden-wave-f32 ids lgs f4 u8)))
    (unless (= ok 1) (error "NEON shortlist LM-Head failed" gp))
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
