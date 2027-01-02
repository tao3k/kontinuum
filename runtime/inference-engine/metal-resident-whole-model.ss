;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Whole-Model `1-CB` Resident Metal UMA Executor
;;; (`runtime/inference-engine/metal-resident-whole-model.ss`).
;;;
;;; Collapses an entire `L`-layer Dense GQA or GQA-MoE forward pass (`sl-s .. sl-e`)
;;; plus optional terminal `FinalNorm -> LM-Head -> [Softcap] -> [ArgmaxTop2]` into
;;; ONE single Metal Command Buffer (`1-CB`), combining:
;;;   - Pre-baked in-place patchable `256B` dispatch tape (`PTC-1`)
;;;   - Deferred dirty-range KV coherence & terminal `bh` elision (`DKF-1/2`)
;;;   - Vector `half4 -> float4` `FP16` 2D weights (`VFP-2`)
;;;   - GPU-resident GQA-MoE top-K router + routed/shared experts (`WMO-1`)
;;;   - Two-stage `P=32` multi-TG argmax epilogue for `V > 8192` (`MTA-2` / `GEP-3`)
;;;   - `0-ULP` `M=8` row-tiled Prefill GEMM for `M >= 8` (`TPG-3`)
;;; Strictly `< 390` LOC, zero OS mutexes, zero raw shader strings, `CSRC_DIFF = 0`.

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits u32s->u8v-le GpuTapeOps. tape-pack-dispatch!)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/batch-smp-pool
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-moe-pack
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-tape-cache
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-kv-mirror
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.))

(export metal-resident-exec-whole-model-1cb!)

(declare (block) (standard-bindings) (extended-bindings))

(def +wm-eps-bits+ (f32->u32-bits 1e-5))
(def (%wm-ceil128 (n : :fixnum)) => :fixnum (fxquotient (fx+ n 127) 128))
(def (%wm-row-unmasked? mask) (or (not mask) (and (integer? mask) (<= mask 0))))

(def (%wm-rms! ctx tape rec bx bw by m d (bx-off 0))
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-rms ctx) m 1 1 32 1 1
    (list (list 0 bx bx-off) (list 1 bw 0) (list 2 by 0))
    (list (list 3 (u32s->u8v-le (list m d +wm-eps-bits+)))))
  (fx+ rec 1))

(def (%wm-glu! pso tape rec bwg bwu bx ba fdim hdim m act-k)
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 pso
    (metal-resident-ceil4 fdim) (metal-resident-ceil4 m) 1 32 4 1
    (list (list 0 bwg 0) (list 1 bwu 0) (list 2 bx 0) (list 3 ba 0))
    (list (list 4 (u32s->u8v-le (list fdim hdim m act-k 0 0)))))
  (fx+ rec 1))

(def (%wm-resadd! ctx tape rec bx bd n)
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-resadd ctx)
    (%wm-ceil128 n) 1 1 128 1 1
    (list (list 0 bx 0) (list 1 bd 0))
    (list (list 2 (u32s->u8v-le (list n 0)))))
  (fx+ rec 1))

(def (%wm-softcap! ctx tape rec bl n fcap)
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 (metal-resident-ctx-pso-softcap ctx)
    (%wm-ceil128 n) 1 1 128 1 1
    (list (list 0 bl 0))
    (list (list 1 (u32s->u8v-le (list n (f32->u32-bits fcap))))))
  (fx+ rec 1))

(def (%wm-pack-attn-pair! papr psdp tape rec bq bk bv bqn bkn bvn kcb vcb bao
                          nh nkv hd qd kvd row-off m-sub pos0 kloff flags rth-b sw scale-b acap-b)
  (tape-pack-dispatch! GpuTapeOps. tape rec 0 papr (fx+ nh nkv) m-sub 1 32 1 1
    (list (list 0 bq 0) (list 1 bk 0) (list 2 bv 0)
          (list 3 bqn 0) (list 4 bkn 0) (list 5 bvn 0)
          (list 6 kcb 0) (list 7 vcb 0))
    (list (list 8 (u32s->u8v-le (list nh nkv hd qd kvd row-off m-sub pos0 kloff flags +wm-eps-bits+ rth-b)))))
  (tape-pack-dispatch! GpuTapeOps. tape (fx+ rec 1) 0 psdp nh m-sub 1 32 1 1
    (list (list 0 bq 0) (list 1 kcb 0) (list 2 vcb 0) (list 3 bao 0))
    (list (list 4 (u32s->u8v-le (list nh nkv hd qd kvd row-off m-sub pos0 kloff sw scale-b acap-b)))))
  (fx+ rec 2))

(def (%wm-w2d! ctx w (f16? : :boolean))
  (if f16? (metal-resident-ensure-weight-f16-buf! ctx w)
           (metal-resident-ensure-weight-buf! ctx w)))

(def (%wm-eligible? ctx model rows p-idxs m sl-s sl-e any-edvm? hdim ffnd nh nexp topk moed shd) => :boolean
  (if (let ((lvec (model-prop model 'layers))
            (moe? (fx> nexp 0)))
        (and (metal-resident-ctx? ctx)
             (not any-edvm?) (fx> m 0) (fx< sl-s sl-e)
             (if moe? (and (fx<= nexp 1024) (fx> topk 0) (fx<= topk nexp) (fx> moed 0))
                      (fx> ffnd 0))
             (let ((kvdt (model-kv-dtype model)))
               (or (fx= kvdt +dtype-f32+) (fx= kvdt +dtype-f16+)))
             (not (fx= (model-state-kind model) +state-mla-latent+))
             (let clp ((p 0))
               (or (fx>= p m)
                   (let ((s (batch-row-seq (vector-ref rows (vector-ref p-idxs p)))))
                     (and (emmu-seq? s) (not (emuu-kv.seq-layout s)) (clp (fx+ p 1))))))
             (let llp ((l sl-s))
               (or (fx>= l sl-e)
                   (let* ((lw (vector-ref lvec l)) (wq (layer-weights-wq lw))
                          (wk (layer-weights-wk lw)) (wo (layer-weights-wo lw))
                          (qd (if (and (f32vector? wq) (fx> hdim 0)) (fxquotient (f32vector-length wq) hdim) 0))
                          (hd (if (fx> nh 0) (fxquotient qd nh) 0)))
                     (and (not (fx= (layer-weights-kind lw) +layer-linear-ssm+))
                          (f32vector? wq) (f32vector? wk) (f32vector? wo)
                          (f32vector? (layer-weights-rms-att lw))
                          (f32vector? (layer-weights-rms-ffn lw))
                          (if moe?
                            (wm-moe-layer-ok? lw nexp topk moed shd)
                            (and (f32vector? (layer-weights-w-gate lw))
                                 (f32vector? (layer-weights-w-up lw))
                                 (f32vector? (layer-weights-w-down lw))))
                          (fx> hd 0) (fx<= hd 512) (fx= (fxmodulo hd 2) 0)
                          (llp (fx+ l 1))))))))
    #t #f))

;; Whole-Model `1-CB` Executor (`WM-1..4`, `DKF-1..4`, `PTC-1`, `VFP-2`, `GEP-3`, `WMO-1`, `MTA-2`, `TPG-3`):
;; Returns `(values ran-1cb? lm-done? ev-lo ev-epi)`.
(def (metal-resident-exec-whole-model-1cb!
       model rows p-idxs m sl-s sl-e nl-phys h-v max-q max-kv
       any-edvm? row-eval? row-wl? lm-lv ser-sc)
  (let* ((ctx   (current-metal-resident-ctx))
         (hdim  (model-hidden-dim model))
         (nexp  (model-n-routed-experts model))
         (moe?  (fx> nexp 0))
         (topk  (if moe? (model-n-experts-per-tok model) 0))
         (moed  (if moe? (model-prop model 'moe-ffn-dim 0) 0))
         (shd   (if moe? (model-prop model 'shared-ffn-dim 0) 0))
         (rkind (if moe? (model-moe-routing-kind model) 0))
         (ffnd  (if moe? 0 (model-prop model 'ffn-dim 0)))
         (nh    (model-prop model 'n-heads 1))
         (nkv   (model-prop model 'n-kv-heads 1))
         (vsz   (model-vocab-size model))
         (lvec  (model-prop model 'layers))
         (nl-sl (fx- sl-e sl-s)))
    (if (not (%wm-eligible? ctx model rows p-idxs m sl-s sl-e any-edvm? hdim ffnd nh nexp topk moed shd))
      (values #f #f #f #f)
      (let* ((eval-ps (if (fx< sl-e nl-phys) '()
                        (let el ((p 0) (acc '()))
                          (if (fx>= p m) (reverse acc)
                            (let ((idx (vector-ref p-idxs p)))
                              (el (fx+ p 1) (if (or (not row-eval?) (vector-ref row-eval? idx)) (cons p acc) acc)))))))
             (n-eval   (length eval-ps))
             (eval-p0  (if (pair? eval-ps) (car eval-ps) 0))
             (lm-head  (model-prop model 'lm-head #f))
             (rms-fin  (model-prop model 'rms-final #f))
             (fcap     (model-final-logit-softcap model))
             (no-vqi?  (not (model-prop model 'vocab-quotient-index #f)))
             (do-lm?   (and (fx>= sl-e nl-phys) no-vqi? (fx> vsz 0)
                            (f32vector? lm-head) (f32vector? rms-fin)
                            (or (fx= n-eval m) (fx= n-eval 1))))
             (skip-lm? (and (fx>= sl-e nl-phys) (fx= n-eval 0)))
             (elide-bh? (and (fx>= sl-e nl-phys) (or do-lm? skip-lm?)))
             (gpu-epi? (and do-lm?
                            (let gl ((xs eval-ps))
                              (or (null? xs)
                                  (let* ((idx (vector-ref p-idxs (car xs)))
                                         (r   (vector-ref rows idx)))
                                    (and (not (vector-ref row-wl? idx))
                                         (%wm-row-unmasked? (batch-row-mask r))
                                         (gl (cdr xs))))))))
             (f16?     (eq? (metal-resident-weight-dtype) 'f16))
             (ev-lo    (and do-lm? (not gpu-epi?)
                         (let ((lo (make-vector n-eval #f)))
                           (let fl ((xs eval-ps) (ep 0))
                             (when (pair? xs)
                               (let* ((p (car xs)) (idx (vector-ref p-idxs p)))
                                 (vector-set! lo ep (if (vector-ref row-wl? idx) (make-f32vector vsz 0.0) (vector-ref lm-lv p))))
                               (fl (cdr xs) (fx+ ep 1))))
                           lo)))
             (ev-epi   (and gpu-epi? (make-u8vector (fx* n-eval 16) 0)))
             (ffn-mac  (if moe? (* (+ nexp (* 3 topk moed) (* 3 shd)) hdim m) (* 3 ffnd hdim m)))
             (total-macs (+ (* nl-sl (+ (* (+ max-q (* 2 max-kv) max-q) hdim m) ffn-mac))
                            (if do-lm? (* vsz hdim n-eval) 0)))
             (seq0   (batch-row-seq (vector-ref rows (vector-ref p-idxs 0))))
             (pos0   (batch-row-pos (vector-ref rows (vector-ref p-idxs 0))))
             (single-contig?
               (let clp ((p 1))
                 (or (fx>= p m)
                     (let ((r (vector-ref rows (vector-ref p-idxs p))))
                       (and (eq? (batch-row-seq r) seq0)
                            (fx= (batch-row-pos r) (fx+ pos0 p))
                            (clp (fx+ p 1)))))))
             (shape-key (metal-resident-tape-shape-key
                          sl-s sl-e m n-eval eval-p0 do-lm? gpu-epi? f16? single-contig?))
             (ok?
               (metal-resident-run-locked! ctx total-macs
                 (lambda (ctx dev)
                   (let* ((seq-ranges
                            (let lp ((p 0) (acc '()))
                              (if (fx>= p m) (reverse acc)
                                (let* ((r (vector-ref rows (vector-ref p-idxs p)))
                                       (s (batch-row-seq r)) (pos (batch-row-pos r)) (c (assq s acc)))
                                  (if c
                                    (begin (when (fx< pos (cadr c)) (set-car! (cdr c) pos))
                                           (when (fx> pos (cddr c)) (set-cdr! (cdr c) pos))
                                           (lp (fx+ p 1) acc))
                                    (lp (fx+ p 1) (cons (cons s (cons pos pos)) acc)))))))
                          (kv-hits 0) (kv-hyds 0) (kv-ok? #t)
                          (seq-ents
                            (map (lambda (sr)
                                   (if (not kv-ok?) (cons (car sr) #f)
                                     (let-values (((ent h? hy?)
                                                   (metal-resident-kv-ensure-seq!
                                                     ctx dev model (car sr) (cadr sr) (cddr sr)
                                                     nl-phys sl-s sl-e max-kv ser-sc)))
                                       (if (not ent) (begin (set! kv-ok? #f) (cons (car sr) #f))
                                         (begin (when h? (set! kv-hits (fx+ kv-hits 1)))
                                                (when hy? (set! kv-hyds (fx+ kv-hyds 1)))
                                                (cons (car sr) ent))))))
                                 seq-ranges)))
                     (if (not kv-ok?) #f
                       (let* ((bq-el  (fxmax (fx* m max-q) (fxmax (fx* m nexp) (if do-lm? (fx* n-eval vsz) 0))))
                              (bkv-el (fxmax (fx* m max-kv) (fx* m topk)))
                              (ba-el  (fxmax (fxmax (fx* m ffnd) (fxmax (fx* m topk moed) (fx* m shd)))
                                             (if (and gpu-epi? (fx> vsz +wm-argmax-2stage-threshold+))
                                               (fx* n-eval 128) 0)))
                              (bao-el (fxmax (fx* m max-q) (if (and moe? (fx> shd 0)) (fx* m hdim) 0)))
                              (bh  (metal-resident-ensure-slot! ctx 5 (fx* m hdim 4)))
                              (bx  (metal-resident-ensure-slot! ctx 0 (fx* m hdim 4)))
                              (bq  (metal-resident-ensure-slot! ctx 1 (fx* bq-el 4)))
                              (bk  (metal-resident-ensure-slot! ctx 2 (fx* bkv-el 4)))
                              (bv  (metal-resident-ensure-slot! ctx 3 (fx* bkv-el 4)))
                              (ba  (metal-resident-ensure-slot! ctx 4 (fx* ba-el 4)))
                              (bo  (metal-resident-ensure-slot! ctx 6 (fxmax (fx* m hdim 4) (if gpu-epi? (fx* n-eval 16) 0))))
                              (bao (metal-resident-ensure-slot! ctx 7 (fx* bao-el 4))))
                         (if (or (fx< bh 0) (fx< bx 0) (fx< bq 0) (fx< bk 0) (fx< bv 0)
                                 (fx< ba 0) (fx< bo 0) (fx< bao 0)) #f
                           (let ((hit-ent (metal-resident-tape-cache-lookup ctx model shape-key))
                                 (sdpa-n 0) (f16-n 0) (moe-n 0) (arg2-n 0) (m8-n 0) (ran-ok? #f))
                             (blind-gpu-dev-write-buf! dev bh 0 (metal-resident-pack-in! ctx h-v m hdim) (fx* m hdim 4))
                             (if hit-ent
                               (let ((g9s (metal-resident-tape-entry-g9-stats hit-ent)))
                                 (set! sdpa-n (metal-resident-tape-entry-sdpa-n hit-ent))
                                 (set! f16-n  (metal-resident-tape-entry-f16-n hit-ent))
                                 (when (vector? g9s)
                                   (set! moe-n  (vector-ref g9s 0))
                                   (set! arg2-n (vector-ref g9s 1))
                                   (set! m8-n   (vector-ref g9s 2)))
                                 (set! ran-ok?
                                   (metal-resident-tape-cache-patch-and-submit!
                                     ctx hit-ent single-contig? seq-ents rows p-idxs pos0 max-kv)))
                               (let* ((per-l (if moe? 17 12))
                                      (need-recs (fx+ (fx* nl-sl (fx+ per-l (if single-contig? 2 (fx* 2 m))))
                                                      (if do-lm? (if gpu-epi? 5 3) 0)))
                                      (tape   (make-u8vector (fx* need-recs 256) 0))
                                      (npatch (fx* nl-sl (if single-contig? 1 m)))
                                      (pbases (make-s32vector npatch 0))
                                      (plyrs  (make-s32vector npatch 0))
                                      (prows  (make-s32vector npatch 0))
                                      (pidx   0)
                                      (act-k  (model-ffn-act-kind model))
                                      (sw     (model-sliding-window model))
                                      (acap-b (f32->u32-bits (model-attn-logit-softcap model)))
                                      (rth-b  (f32->u32-bits (model-prop model 'rope-theta 10000.0)))
                                      (k-eq-m (not (fx= (model-attention-k-eq-v model) 0)))
                                      (pglu   (if f16? (metal-resident-ctx-pso-glu-f16 ctx) (metal-resident-ctx-pso-glu ctx)))
                                      (papr   (metal-resident-ctx-pso-attn-prep ctx))
                                      (psdp   (metal-resident-ctx-pso-sdpa ctx))
                                      (rec 0) (w-ok? #t)
                                      (gemm!  (lambda (bw bxx byy r c mm)
                                                (let-values (((nr u8?) (wm-pack-gemm-auto! ctx tape rec f16? bw bxx byy r c mm)))
                                                  (set! rec nr) (when u8? (set! m8-n (fx+ m8-n 1)))))))
                                 (let llp ((l sl-s))
                                   (when (and w-ok? (fx< l sl-e))
                                     (let* ((lw   (vector-ref lvec l))
                                            (wq   (layer-weights-wq lw)) (wk (layer-weights-wk lw))
                                            (wv   (layer-weights-wv lw)) (wo (layer-weights-wo lw))
                                            (kev? (or k-eq-m (not (f32vector? wv))))
                                            (qd   (fxquotient (f32vector-length wq) hdim))
                                            (kvd  (fxquotient (f32vector-length wk) hdim))
                                            (hd   (fxquotient qd nh))
                                            (qn   (layer-weights-q-norm lw)) (kn (layer-weights-k-norm lw))
                                            (vn   (layer-weights-v-norm lw))
                                            (pan  (layer-weights-post-attn-norm lw)) (pffn (layer-weights-post-ffn-norm lw))
                                            (has-q (and (f32vector? qn) (fx>= (f32vector-length qn) hd)))
                                            (has-k (and (f32vector? kn) (fx>= (f32vector-length kn) hd)))
                                            (has-v (and (f32vector? vn) (fx>= (f32vector-length vn) hd)))
                                            (flags (fx+ (if has-q 1 0) (if has-k 2 0) (if has-v 4 0) (if kev? 8 0)))
                                            (brma (metal-resident-ensure-weight-buf! ctx (layer-weights-rms-att lw)))
                                            (bwq  (%wm-w2d! ctx wq f16?)) (bwk (%wm-w2d! ctx wk f16?))
                                            (bwv  (if kev? bk (%wm-w2d! ctx wv f16?)))
                                            (bqn  (if has-q (metal-resident-ensure-weight-buf! ctx qn) bq))
                                            (bkn  (if has-k (metal-resident-ensure-weight-buf! ctx kn) bq))
                                            (bvn  (if has-v (metal-resident-ensure-weight-buf! ctx vn) bq))
                                            (bwo  (%wm-w2d! ctx wo f16?))
                                            (bpan (if (f32vector? pan) (metal-resident-ensure-weight-buf! ctx pan) 0))
                                            (brmf (metal-resident-ensure-weight-buf! ctx (layer-weights-rms-ffn lw)))
                                            (bpff (if (f32vector? pffn) (metal-resident-ensure-weight-buf! ctx pffn) 0)))
                                       (if (or (fx< brma 0) (fx< bwq 0) (fx< bwk 0) (fx< bwv 0) (fx< bqn 0)
                                               (fx< bkn 0) (fx< bvn 0) (fx< bwo 0) (fx< bpan 0) (fx< brmf 0) (fx< bpff 0))
                                         (set! w-ok? #f)
                                         (let ((scale-b (f32->u32-bits (fl/ 1.0 (flsqrt (exact->inexact hd)))))
                                               (vb-src  (if kev? bk bv)))
                                           (set! rec (%wm-rms! ctx tape rec bh brma bx m hdim))
                                           (gemm! bwq bx bq qd hdim m)
                                           (gemm! bwk bx bk kvd hdim m)
                                           (unless kev? (gemm! bwv bx bv kvd hdim m))
                                           (when f16? (set! f16-n (fx+ f16-n (if kev? 3 4))))
                                           (if single-contig?
                                             (let* ((ent (cdar seq-ents)) (kloff (fx* l (vector-ref ent 2) max-kv)))
                                               (s32vector-set! pbases pidx (fx* rec 256))
                                               (s32vector-set! plyrs pidx l) (s32vector-set! prows pidx 0)
                                               (set! pidx (fx+ pidx 1))
                                               (set! rec (%wm-pack-attn-pair! papr psdp tape rec bq bk vb-src bqn bkn bvn
                                                           (vector-ref ent 0) (vector-ref ent 1) bao
                                                           nh nkv hd qd kvd 0 m pos0 kloff flags rth-b sw scale-b acap-b))
                                               (set! sdpa-n (fx+ sdpa-n 1)))
                                             (let plp ((p 0))
                                               (when (fx< p m)
                                                 (let* ((r (vector-ref rows (vector-ref p-idxs p)))
                                                        (ent (cdr (assq (batch-row-seq r) seq-ents)))
                                                        (kloff (fx* l (vector-ref ent 2) max-kv)))
                                                   (s32vector-set! pbases pidx (fx* rec 256))
                                                   (s32vector-set! plyrs pidx l) (s32vector-set! prows pidx p)
                                                   (set! pidx (fx+ pidx 1))
                                                   (set! rec (%wm-pack-attn-pair! papr psdp tape rec bq bk vb-src bqn bkn bvn
                                                               (vector-ref ent 0) (vector-ref ent 1) bao
                                                               nh nkv hd qd kvd p 1 (batch-row-pos r) kloff flags rth-b sw scale-b acap-b))
                                                   (set! sdpa-n (fx+ sdpa-n 1)))
                                                 (plp (fx+ p 1)))))
                                           (gemm! bwo bao bo hdim qd m)
                                           (when (f32vector? pan) (set! rec (%wm-rms! ctx tape rec bo bpan bo m hdim)))
                                           (set! rec (%wm-resadd! ctx tape rec bh bo (fx* m hdim)))
                                           (set! rec (%wm-rms! ctx tape rec bh brmf bx m hdim))
                                           (if moe?
                                             (let-values (((mok? nrec fa ma m8a)
                                                           (wm-pack-moe-ffn! ctx lw tape rec f16? bx bq bk bv ba bo bao
                                                             m hdim nexp topk moed shd rkind act-k)))
                                               (if (not mok?) (set! w-ok? #f)
                                                 (begin (set! rec nrec) (set! f16-n (fx+ f16-n fa))
                                                        (set! moe-n (fx+ moe-n ma)) (set! m8-n (fx+ m8-n m8a)))))
                                             (let ((bwg (%wm-w2d! ctx (layer-weights-w-gate lw) f16?))
                                                   (bwu (%wm-w2d! ctx (layer-weights-w-up lw) f16?))
                                                   (bwd (%wm-w2d! ctx (layer-weights-w-down lw) f16?)))
                                               (if (or (fx< bwg 0) (fx< bwu 0) (fx< bwd 0)) (set! w-ok? #f)
                                                 (begin (set! rec (%wm-glu! pglu tape rec bwg bwu bx ba ffnd hdim m act-k))
                                                        (gemm! bwd ba bo hdim ffnd m)
                                                        (when f16? (set! f16-n (fx+ f16-n 2)))))))
                                           (when w-ok?
                                             (when (f32vector? pffn) (set! rec (%wm-rms! ctx tape rec bo bpff bo m hdim)))
                                             (set! rec (%wm-resadd! ctx tape rec bh bo (fx* m hdim)))))))
                                     (llp (fx+ l 1))))
                                 (when (and w-ok? do-lm?)
                                   (let ((brmf2  (metal-resident-ensure-weight-buf! ctx rms-fin))
                                         (blmw   (%wm-w2d! ctx lm-head f16?))
                                         (bh-off (if (fx= n-eval 1) (fx* eval-p0 hdim 4) 0)))
                                     (if (or (fx< brmf2 0) (fx< blmw 0))
                                       (set! w-ok? #f)
                                       (begin
                                         (set! rec (%wm-rms! ctx tape rec bh brmf2 bx n-eval hdim bh-off))
                                         (gemm! blmw bx bq vsz hdim n-eval)
                                         (when f16? (set! f16-n (fx+ f16-n 1)))
                                         (when (fl> fcap 0.0)
                                           (set! rec (%wm-softcap! ctx tape rec bq (fx* n-eval vsz) fcap)))
                                         (when gpu-epi?
                                           (let-values (((nr u2?) (wm-pack-argmax-epilogue! ctx tape rec bq ba bo n-eval vsz)))
                                             (set! rec nr)
                                             (when u2? (set! arg2-n (fx+ arg2-n 1)))))))))
                                 (when w-ok?
                                   (metal-resident-tape-cache-put!
                                     ctx model shape-key tape rec sdpa-n f16-n (vector moe-n arg2-n m8-n)
                                     pbases plyrs prows)
                                   (metal-resident-record-tape-miss!)
                                   (set! ran-ok? (metal-resident-submit-tape-and-wait! ctx tape rec)))))
                             (and ran-ok?
                                  (begin
                                    (when do-lm?
                                      (if gpu-epi?
                                        (begin
                                          (blind-gpu-dev-read-buf! dev bo 0 ev-epi (fx* n-eval 16))
                                          (metal-resident-record-gpu-argmax!
                                            n-eval (fx* n-eval (fxmax 0 (fx- (fx* vsz 4) 16)))))
                                        (metal-resident-read-out! ctx bq 1 ev-lo n-eval vsz)))
                                    (if elide-bh?
                                      (metal-resident-record-bh-elided!)
                                      (metal-resident-read-out! ctx bh 2 h-v m hdim))
                                    (metal-resident-kv-mark-dirty! ctx model seq-ents rows p-idxs m sl-s sl-e)
                                    (when (fx> f16-n 0) (metal-resident-record-fp16-dispatches! f16-n))
                                    (when (or moe? (fx> arg2-n 0) (fx> m8-n 0))
                                      (metal-resident-record-g9-telemetry! (if moe? 1 0) moe-n arg2-n m8-n))
                                    (metal-resident-record-whole-model-telemetry!
                                      sdpa-n kv-hits kv-hyds
                                      (fx+ (fx* (if moe? (fx+ 4 topk (if (fx> shd 0) 1 0)) 3) nl-sl)
                                           (if do-lm? 0 -1)))
                                    #t)))))))))))
        (if ok?
          (values #t (or do-lm? skip-lm?) ev-lo ev-epi)
          (values #f #f #f #f))))))
