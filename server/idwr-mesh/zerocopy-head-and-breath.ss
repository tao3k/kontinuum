;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Elastic Spine Breathing + Zero-Copy Row `token_embd` &
;;; Tiled `output.weight` LM-Head Streaming + 4-Metric Honest Darwin Memory Audit
;;; (`server/idwr-mesh/zerocopy-head-and-breath.ss`, `REQ-IDWR-63`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/native-sidecar-capabilities
        :tao3k/kontinuum/server/idwr-mesh/scheme-gguf-index
        :tao3k/kontinuum/server/idwr-mesh/spine-lda-wavefront)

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

(.def (ZeroCopyEmbdHead. self)
  engine-id:  'zerocopy-embd-head
  role:       'row-embd-and-tiled-lm-head-zerocopy
  handle-box: #f
  gguf-path:  "")

;; REQ-IDWR-103: Open from a shared AOT Scheme GGUF index (ZERO C GGUF parsing!).
(def (open-zerocopy-embd-head-from-index! gidx)
  (let ((h (gguf-index->embd-head-open gidx)))
    (.o (:: @ ZeroCopyEmbdHead.)
        handle-box: (box h)
        gguf-path:  (gguf-index-path gidx))))

(def (open-zerocopy-embd-head! p-path)
  (let ((gidx (if (string? p-path)
                (gguf-parse-header-scheme p-path)
                p-path)))
    (open-zerocopy-embd-head-from-index! gidx)))

(def (close-zerocopy-embd-head! zh)
  (when zh
    (let ((h (unbox (.@ zh handle-box))))
      (when h
        (c-kont-idwr-zc-embd-head-close h)
        (set-box! (.@ zh handle-box) #f)))))

(def (zerocopy-embd-lookup-wave! zh tids-u32 (out-f32 #f))
  (let* ((h   (unbox (.@ zh handle-box)))
         (n   (u32vector-length tids-u32))
         (f3  (make-f64vector 3 0.0))
         (u6  (make-u64vector 6 0))
         (buf (or out-f32 (make-f32vector 1 0.0)))
         (cap (if out-f32 (f32vector-length out-f32) 0))
         (ok  (c-kont-idwr-zc-embd-lookup-wave h tids-u32 n buf cap f3 u6)))
    (unless (= ok 1) (error "ZeroCopyEmbdHead lookup failed" (.@ zh gguf-path)))
    `((wall-ms                . ,(f64vector-ref f3 0))
      (l2-norm                . ,(f64vector-ref f3 1))
      (compression-x          . ,(f64vector-ref f3 2))
      (vocab-size             . ,(u64vector-ref u6 0))
      (hidden-dim             . ,(u64vector-ref u6 1))
      (full-embd-mb           . ,(u64vector-ref u6 2))
      (peak-window-kb         . ,(u64vector-ref u6 3))
      (anon-weight-slab-bytes . ,(u64vector-ref u6 4))
      (dtype                  . ,(u64vector-ref u6 5)))))

(def (zerocopy-lm-head-tile-argmax! zh hidden-f32 tile-mb (n-threads 8))
  (let* ((h   (unbox (.@ zh handle-box)))
         (hl  (f32vector-length hidden-f32))
         (f4  (make-f64vector 4 0.0))
         (u8  (make-u64vector 8 0))
         (ok  (c-kont-idwr-zc-lm-head-tile-argmax h hidden-f32 hl tile-mb n-threads f4 u8)))
    (unless (= ok 1) (error "ZeroCopyEmbdHead LM-Head tiled argmax failed" (.@ zh gguf-path)))
    `((wall-ms                . ,(f64vector-ref f4 0))
      (best-logit             . ,(f64vector-ref f4 1))
      (logit-l2-norm          . ,(f64vector-ref f4 2))
      (compression-x          . ,(f64vector-ref f4 3))
      (argmax-id              . ,(u64vector-ref u8 0))
      (vocab-size             . ,(u64vector-ref u8 1))
      (full-head-mb           . ,(u64vector-ref u8 2))
      (peak-tile-mb           . ,(u64vector-ref u8 3))
      (tiles-run              . ,(u64vector-ref u8 4))
      (anon-weight-slab-bytes . ,(u64vector-ref u8 5))
      (head-is-tied           . ,(= 1 (u64vector-ref u8 6)))
      (dtype                  . ,(u64vector-ref u8 7)))))

;; REQ-IDWR-111: 100% Pure-Scheme 4-Metric Honest Darwin Memory Audit composing the
;; 4-Domain Native Sidecar Capability Facade (ZERO dedicated `memory-audit` C FFI!).
(def (memory-audit-4metric sw (min-headroom-mb 2048))
  (let* ((mem   (cap-darwin-memory-breakdown))
         (vm    (cap-darwin-vm-probe min-headroom-mb))
         (mtl   (if sw (cdr (assq 'alloc-mb (cap-metal-alloc-info))) 0)))
    `((phys-footprint-mb  . ,(cdr (assq 'phys-footprint-mb mem)))
      (resident-mb        . ,(cdr (assq 'resident-mb mem)))
      (mtl-alloc-mb       . ,mtl)
      (darwin-headroom-mb . ,(cdr (assq 'avail-ram-mb vm)))
      (internal-anon-mb   . ,(cdr (assq 'internal-anon-mb mem)))
      (external-file-mb   . ,(cdr (assq 'external-file-mb mem))))))

(def (spine-breathe-slots! sw target-slots (expand-eids-u32 #f) (expand-stride 0))
  (let* ((h   (unbox (.@ sw handle-box)))
         (u4  (make-u64vector 4 0))
         (ev  (or expand-eids-u32 (make-u32vector 1 0)))
         (ok  (c-kont-idwr-spine-lda-breathe-slots h target-slots ev expand-stride u4)))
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

(def (zerocopy-lm-head-neon-wave! zh hidden-wave-f32 wave-tokens tile-mb (n-threads 8))
  (let* ((h    (unbox (.@ zh handle-box)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (c-kont-idwr-zc-lm-head-neon-wave
                 h hidden-wave-f32 wave-tokens tile-mb n-threads ids lgs f4 u8)))
    (unless (= ok 1) (error "NEON wavefront LM-Head failed" (.@ zh gguf-path)))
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

(def (zerocopy-lm-head-shortlist-neon! zh hidden-wave-f32 wave-tokens start-id count (n-threads 8))
  (let* ((h    (unbox (.@ zh handle-box)))
         (ids  (make-u32vector wave-tokens 0))
         (lgs  (make-f32vector wave-tokens 0.0))
         (f4   (make-f64vector 4 0.0))
         (u8   (make-u64vector 8 0))
         (ok   (c-kont-idwr-zc-lm-head-shortlist-neon
                 h hidden-wave-f32 wave-tokens start-id count n-threads ids lgs f4 u8)))
    (unless (= ok 1) (error "NEON shortlist LM-Head failed" (.@ zh gguf-path)))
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
