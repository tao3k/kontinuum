;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Full 6-Stage End-to-End 4D Zero-Copy Epistemic Pipeline
;;; (`server/idwr-mesh/epistemic-pipeline.ss`, `REQ-IDWR-65`).
;;;
;;; Wires ALL six real-hardware stages into ONE zero-copy single-process flow:
;;;   Stage 1: GGUF Native BPE Encode (248K/262K vocab) -> real Token IDs
;;;   Stage 2: Zero-Copy Row `token_embd` (32 KiB window, Q5_K/Q6_K, 0 B MAP_ANON)
;;;   Stage 3: 4D Depth x Width Early-Exit MoE + Analytic L2-LDA + ASCENT Hot-Reload
;;;            + Elastic Spine Breathing (`2/L <-> 1/L <-> 2/L`) on Metal 3 AMX
;;;   Stage 4: Per-Token RMS Normalization (unit RMS transformer `output_norm`)
;;;   Stage 5: Fused ARM64 NEON `vdotq_s32` 16 MiB Tiled LM-Head + `V_short=4096`
;;;   Stage 6: GGUF Native BPE Decode -> UTF-8 output pieces + 4-Metric Darwin Audit.

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/decode/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/decode/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/decode/features/spine-migration/migration
        :tao3k/kontinuum/server/idwr-mesh/depth-width-wavefront
        :tao3k/kontinuum/server/idwr-mesh/zerocopy-head-and-breath)

(export EpistemicFourDPipeline.
        open-epistemic-pipeline!
        close-epistemic-pipeline!
        run-epistemic-4d-prompt-wave!
        idwr-e2e-4d-pipeline-admitted?)

(.def (EpistemicFourDPipeline. self)
  engine-id:   'epistemic-pipeline
  role:        'end-to-end-4d-zerocopy-moe-pipeline
  model-id:    ""
  n-layers:    0
  n-experts:   0
  k-max:       8
  wave-toks:   32
  min-exit:    24
  tok-box:     #f
  pager-box:   #f
  zh-box:      #f
  sw-box:      #f
  ctrl-box:    #f)

(def (open-epistemic-pipeline! p-model-id gguf-path kidx-path p-layers p-experts p-k-max p-wave p-min-exit)
  (let* ((tok   (open-gguf-bpe-tokenizer gguf-path))
         (pager (let-values (((p _us _hit) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) p))
         (_     (unless pager (gguf-tok-close! tok) (error "Failed to open sparse pager" gguf-path)))
         (zh    (open-zerocopy-embd-head! gguf-path))
         (sw    (open-spine-lda-wavefront! pager p-model-id p-layers p-wave p-k-max 2))
         (ctrl  (make-depth-width-controller sw p-layers p-min-exit 850)))
    (.o (:: @ EpistemicFourDPipeline.)
        model-id:  p-model-id
        n-layers:  p-layers
        n-experts: p-experts
        k-max:     p-k-max
        wave-toks: p-wave
        min-exit:  p-min-exit
        tok-box:   (make-atomic-box tok)
        pager-box: (make-atomic-box pager)
        zh-box:    (make-atomic-box zh)
        sw-box:    (make-atomic-box sw)
        ctrl-box:  (make-atomic-box ctrl))))

(def (close-epistemic-pipeline! pipe)
  (when pipe
    (let ((sw (atomic-box-ref (.@ pipe sw-box))))
      (when sw (close-spine-lda-wavefront! sw) (atomic-box-set! (.@ pipe sw-box) #f)))
    (let ((zh (atomic-box-ref (.@ pipe zh-box))))
      (when zh (close-zerocopy-embd-head! zh) (atomic-box-set! (.@ pipe zh-box) #f)))
    (let ((pg (atomic-box-ref (.@ pipe pager-box))))
      (when pg (idwr-pager-close! pg) (atomic-box-set! (.@ pipe pager-box) #f)))
    (let ((tk (atomic-box-ref (.@ pipe tok-box))))
      (when tk (gguf-tok-close! tk) (atomic-box-set! (.@ pipe tok-box) #f)))))

(def (%rms-norm-wave! act-f32 wave-toks H)
  ;; Standard transformer final RMSNorm (`output_norm`) per token row -> unit RMS!
  (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
    (let ((off (* b H)))
      (let lp ((d 0) (sq 0.0))
        (if (fx= d H)
          (let* ((rms (sqrt (+ (/ sq (exact->inexact H)) 1e-6)))
                 (inv (/ 1.0 rms)))
            (do ((j 0 (fx+ j 1))) ((fx= j H))
              (f32vector-set! act-f32 (+ off j) (* (f32vector-ref act-f32 (+ off j)) inv))))
          (let ((v (f32vector-ref act-f32 (+ off d))))
            (lp (fx+ d 1) (+ sq (* v v)))))))))

(def (%build-regime-data n-layers wave-toks k-max n-experts offset)
  (let* ((tot   (* n-layers wave-toks k-max))
         (eids  (make-u32vector tot 0))
         (wts   (make-f32vector tot 0.0))
         (sflat (make-u32vector (* n-layers 2) 0))
         (svec  (make-vector n-layers #f)))
    (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
      (let* ((e0 (modulo (+ (* L 11) offset) n-experts))
             (e1 (modulo (+ e0 7) n-experts)))
        (u32vector-set! sflat (* L 2) e0)
        (u32vector-set! sflat (+ (* L 2) 1) e1)
        (vector-set! svec L (vector e0 e1))
        (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
          (let klp ((k 0) (w 1.0))
            (when (fx< k k-max)
              (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                     (eid (modulo (+ e0 (* k 7)) n-experts)))
                (u32vector-set! eids idx eid)
                (f32vector-set! wts  idx w))
              (klp (fx+ k 1) (* w 0.46)))))))
    (values eids wts sflat svec)))

;; Executes the complete 6-stage real-text-to-real-text 4D Zero-Copy Pipeline!
(def (run-epistemic-4d-prompt-wave! pipe prompt-str)
  (let* ((tok      (atomic-box-ref (.@ pipe tok-box)))
         (zh       (atomic-box-ref (.@ pipe zh-box)))
         (sw       (atomic-box-ref (.@ pipe sw-box)))
         (ctrl     (atomic-box-ref (.@ pipe ctrl-box)))
         (n-layers (.@ pipe n-layers))
         (n-exp    (.@ pipe n-experts))
         (k-max    (.@ pipe k-max))
         (wave     (.@ pipe wave-toks))
         ;; Stage 1: Real GGUF Native BPE Encode
         (s32-ids  (make-s32vector 128 0))
         (n-enc    (gguf-tok-encode-into! tok prompt-str s32-ids 128))
         (_        (unless (> n-enc 0) (error "GGUF BPE encode failed" prompt-str)))
         (wave-ids (make-u32vector wave 0)))
    (do ((b 0 (fx+ b 1))) ((fx= b wave))
      (u32vector-set! wave-ids b (max 0 (s32vector-ref s32-ids (modulo b n-enc)))))

    ;; Stage 2: Zero-Copy Row `token_embd` (32 KiB window, 0 B MAP_ANON)
    (let* ((emb-probe (zerocopy-embd-lookup-wave! zh wave-ids))
           (H         (cdr (assq 'hidden-dim emb-probe)))
           (emb-f32   (make-f32vector (* wave H) 0.0))
           (re        (zerocopy-embd-lookup-wave! zh wave-ids emb-f32)))

      ;; Stage 3: Pin Tier-0 Spine + Warm + Real-Embedding 4D Early-Exit MoE +
      ;;          Elastic Spine Breathing (2/L -> 1/L -> 2/L) + ASCENT Hot-Reload!
      (let-values (((eidsA wtsA sflatA svecA) (%build-regime-data n-layers wave k-max n-exp 3))
                   ((eidsB wtsB sflatB svecB) (%build-regime-data n-layers wave k-max n-exp 41)))
        (spine-breathe-slots! sw 2 sflatA 2)
        ;; Warm once + measure 4D Early-Exit directly on REAL Stage-2 token embeddings!
        (run-depth-gated-from-embd! ctrl emb-f32 eidsA wtsA k-max 2 750 0 SLDA-ALIGN-L2-LDA 920 #f)
        (let* ((act-moe (make-f32vector (* wave H) 0.0))
               (rMoE    (run-depth-gated-from-embd!
                          ctrl emb-f32 eidsA wtsA k-max 2 750 0 SLDA-ALIGN-L2-LDA 920 #f act-moe))
               (aud2l   (memory-audit-4metric sw))
               (m2l     (cdr (assq 'mtl-alloc-mb aud2l)))
               ;; Elastic Spine Breath check: 2/L -> 1/L -> 2/L (0 MiB leak!)
               (_       (spine-breathe-slots! sw 1))
               (m1l     (cdr (assq 'mtl-alloc-mb (memory-audit-4metric sw))))
               (_       (spine-breathe-slots! sw 2 sflatA 2))
               (mRe     (cdr (assq 'mtl-alloc-mb (memory-audit-4metric sw))))
               ;; Live whole-model `:gerbil-ascent` causal check (Lean 4 Theorem 16)
               (mig     (make-ascent-spine-migrator sw n-layers 2 svecA 1 1))
               (actB-l  (vector-map vector->list svecB))
               (actA-l  (vector-map vector->list svecA))
               (mRes    (ascent-spine-evaluate-and-migrate! mig actB-l actA-l))
               ;; Stage 4: Per-token RMSNorm (`output_norm`)
               (_       (%rms-norm-wave! act-moe wave H))
               ;; Stage 5: Fused ARM64 NEON 16 MiB Zero-Copy Tiled LM-Head (Full + Shortlist)
               (rLmFull (zerocopy-lm-head-neon-wave! zh act-moe wave 16 8))
               (top0    (cdr (assq 'argmax-0 rLmFull)))
               (rLmSh   (zerocopy-lm-head-shortlist-neon! zh act-moe wave (max 0 (- top0 256)) 4096 8))
               ;; Stage 6: GGUF Native BPE Decode -> real UTF-8 output pieces + Final 4-Metric Audit
               (out-ids (cdr (assq 'argmax-ids rLmFull)))
               (pieces  (let lp ((b 0) (acc '()))
                          (if (fx= b (min 8 wave))
                            (reverse acc)
                            (lp (fx+ b 1)
                                (cons (gguf-tok-decode-piece tok (u32vector-ref out-ids b)) acc)))))
               (nonemp  (let lp ((ps pieces) (c 0))
                          (if (null? ps) c
                            (lp (cdr ps) (if (> (string-length (car ps)) 0) (+ c 1) c)))))
               (audEnd  (memory-audit-4metric sw)))
          `((vocab-size        . ,(gguf-tok-vocab-size tok))
            (prompt-tokens     . ,n-enc)
            (embd-window-kb    . ,(cdr (assq 'peak-window-kb re)))
            (embd-ms           . ,(cdr (assq 'wall-ms re)))
            (moe-tok-per-sec   . ,(cdr (assq 'tok-per-sec rMoE)))
            (moe-wall-ms       . ,(cdr (assq 'wall-ms rMoE)))
            (moe-layers-exec   . ,(cdr (assq 'layers-executed rMoE)))
            (moe-layers-skip   . ,(cdr (assq 'layers-skipped rMoE)))
            (mtl-2l-mb         . ,m2l)
            (mtl-1l-mb         . ,m1l)
            (mtl-reexp-mb      . ,mRe)
            (breath-leak-mb    . ,(max 0 (- mRe m2l)))
            (ascent-ms         . ,(cdr (assq 'ascent-ms mRes)))
            (ascent-thm16      . ,(cdr (assq 'lean-thm16-disjoint mRes)))
            (ascent-migrated   . ,(cdr (assq 'migrations-applied mRes)))
            (lm-full-ms-tok    . ,(cdr (assq 'ms-per-tok rLmFull)))
            (lm-full-tok-s     . ,(cdr (assq 'tok-per-sec rLmFull)))
            (lm-tile-mb        . ,(cdr (assq 'peak-tile-mb rLmFull)))
            (lm-short-ms-tok   . ,(cdr (assq 'ms-per-tok rLmSh)))
            (lm-short-tok-s    . ,(cdr (assq 'tok-per-sec rLmSh)))
            (decoded-pieces    . ,pieces)
            (decoded-nonempty  . ,nonemp)
            (end-audit         . ,audEnd)
            (nan-inf           . ,(cdr (assq 'nan-inf rMoE)))
            (anon-bytes        . ,(+ (cdr (assq 'anon-weight-slab-bytes re))
                                     (cdr (assq 'anon-weight-slab-bytes rMoE))
                                     (cdr (assq 'anon-weight-slab-bytes rLmFull))))))))))

(def (idwr-e2e-4d-pipeline-admitted?
       anon-b peak-mtl peak-lm-tile prompt-toks decoded-nonempty
       ee-skipped ascent-thm16 breath-leak max-ab nan-inf)
  (= 1 (c-kont-idwr-e2e-4d-pipeline-admitted
         anon-b peak-mtl peak-lm-tile prompt-toks decoded-nonempty
         ee-skipped ascent-thm16 breath-leak max-ab nan-inf)))
