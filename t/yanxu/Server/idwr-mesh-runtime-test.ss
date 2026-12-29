;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro GRAND UNIFICATION Verification Harness (`REQ-IDWR-71`,
;;; 200-Mutant Milestone!): Composes ALL 8 Dimensions (1D..8D) in ONE Process
;;; across `42.66 GiB` Dual Models (`Qwen4-35B-A3B` + `Gemma-4-26B-A4B`) with
;;; ZERO Standalone Auxiliary Router RAM (`aux_router_ram_mb == 0`)!

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/depth-width-wavefront
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cegar-microslice-cbf
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/pager
        :tao3k/kontinuum/runtime/emmu-kv/features/spectral-basis/basis
        :tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/controller)

(def (alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (fmt1 x) (/ (round (* x 10.0)) 10.0))
(def (fmt2 x) (/ (round (* x 100.0)) 100.0))
(def (fmt4 x) (/ (round (* x 10000.0)) 10000.0))

(def (extract-top2-per-layer eids-u32 layers wave k-max n-experts)
  (let ((out (make-vector layers #f)) (lstride (* wave k-max)))
    (let loop-l ((L 0))
      (when (< L layers)
        (let ((counts (make-u32vector n-experts 0)))
          (let loop-b ((b 0))
            (when (< b wave)
              (let loop-k ((k 0))
                (when (< k k-max)
                  (let ((e (u32vector-ref eids-u32 (+ (* L lstride) (* b k-max) k))))
                    (when (< e n-experts) (u32vector-set! counts e (+ 1 (u32vector-ref counts e)))))
                  (loop-k (+ k 1))))
              (loop-b (+ b 1))))
          (let ((e0 0) (c0 -1) (e1 1) (c1 -1))
            (let loop-e ((e 0))
              (when (< e n-experts)
                (let ((c (u32vector-ref counts e)))
                  (cond ((> c c0) (set! e1 e0) (set! c1 c0) (set! e0 e) (set! c0 c))
                        ((> c c1) (set! e1 e) (set! c1 c))))
                (loop-e (+ e 1))))
            (let ((v (make-u32vector 2 0)))
              (u32vector-set! v 0 e0) (u32vector-set! v 1 e1) (vector-set! out L v))))
        (loop-l (+ L 1))))
    out))

(def (slots-rel-ppm a b mask wave M match-dirty?)
  (let ((max-diff 0.0) (max-ref 1e-9))
    (let loop-b ((row 0))
      (when (< row wave)
        (let ((is-d (= (bitwise-and (arithmetic-shift mask (- row)) 1) 1)))
          (when (eq? is-d match-dirty?)
            (let ((base (* row M)))
              (let loop-r ((r 0))
                (when (< r M)
                  (let* ((va (f32vector-ref a (+ base r))) (vb (f32vector-ref b (+ base r)))
                         (df (abs (- va vb))) (rf (max (abs va) (abs vb))))
                    (when (> df max-diff) (set! max-diff df))
                    (when (> rf max-ref)  (set! max-ref  rf)))
                  (loop-r (+ r 1)))))))
        (loop-b (+ row 1))))
    (* (/ max-diff max-ref) 1000000.0)))

(def (make-clean-spine-parity-routes eids wts top2 dirty-mask layers wave k-max)
  (let* ((n (u32vector-length eids)) (pe (make-u32vector n 0)) (pw (make-f32vector n 0.0))
         (lstride (* wave k-max)))
    (let loop-l ((L 0))
      (when (< L layers)
        (let ((sp0 (u32vector-ref (vector-ref top2 L) 0)))
          (let loop-b ((b 0))
            (when (< b wave)
              (let ((dirty? (= (bitwise-and (arithmetic-shift dirty-mask (- b)) 1) 1)))
                (let loop-k ((k 0))
                  (when (< k k-max)
                    (let ((idx (+ (* L lstride) (* b k-max) k)))
                      (if dirty?
                          (begin (u32vector-set! pe idx (u32vector-ref eids idx))
                                 (f32vector-set! pw idx (f32vector-ref wts idx)))
                          (begin (u32vector-set! pe idx sp0)
                                 (f32vector-set! pw idx (if (= k 0) 1.0 0.0)))))
                    (loop-k (+ k 1)))))
              (loop-b (+ b 1)))))
        (loop-l (+ L 1))))
    (cons pe pw)))

(def (run-req71-unified-8d-suite!)
  (displayln "=======================================================================")
  (displayln "REQ-IDWR-71 GRAND UNIFICATION (200-MUTANT MILESTONE): 1D..8D Unified Runtime")
  (displayln "=======================================================================")
  (let* ((wave 32) (n-ctx 64) (k-max 4)
         (q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         ;; --- 1. Prepare REAL Gemma-4-26B session prefix (64 tok) + mixed continuation wave (28 in-session + 4 novel OOD) ---
         (gtok  (open-gguf-bpe-tokenizer g-gguf))
         (p-ctx "In Kontinuum IDWR, zero-copy mmap strata and formal CBMC Z3 contracts govern sparse MoE experts across Apple Silicon unified memory. When CEGAR identifies dirty counterexample slots, the continuation frame resumes tail layers without prefix recomputation while the control-barrier function enforces safe co-residency.")
         (p-in  "In Kontinuum IDWR, sparse MoE experts and CEGAR counterexample slots resume under the control-barrier function on Apple Silicon unified memory.")
         (p-ood "Superconducting quantum chromodynamics saxophone symphony caramel espresso volcano.")
         (cbuf  (make-s32vector 128 0)) (nc (gguf-tok-encode-into! gtok p-ctx cbuf 128))
         (ibuf  (make-s32vector 128 0)) (ni (gguf-tok-encode-into! gtok p-in  ibuf 128))
         (obuf  (make-s32vector 128 0)) (no (gguf-tok-encode-into! gtok p-ood obuf 128))
         (_     (gguf-tok-close! gtok))
         (ctids (make-u32vector n-ctx 0))
         (_     (let lp ((i 0)) (when (< i n-ctx) (u32vector-set! ctids i (max 0 (s32vector-ref cbuf (modulo i nc)))) (lp (+ i 1)))))
         ;; Slots 0..3 = novel OOD tokens, Slots 4..31 = in-session tokens!
         (wtids (make-u32vector wave 0))
         (_     (let lp ((i 0))
                  (when (< i wave)
                    (u32vector-set! wtids i (max 0 (if (< i 4)
                                                       (s32vector-ref obuf (modulo i no))
                                                       (s32vector-ref ibuf (modulo (- i 4) ni)))))
                    (lp (+ i 1)))))
         (geh   (open-zerocopy-embd-head! g-gguf))
         (ge0   (zerocopy-embd-lookup-wave! geh wtids))
         (gH    (alist-ref ge0 'hidden-dim))
         (gcemb (make-f32vector (* n-ctx gH) 0.0))
         (gwemb (make-f32vector (* wave  gH) 0.0))
         (_     (zerocopy-embd-lookup-wave! geh ctids gcemb))
         (_     (zerocopy-embd-lookup-wave! geh wtids gwemb))
         (_     (close-zerocopy-embd-head! geh))
         (gdr   (open-zerocopy-dense-router! g-gguf "Gemma-4-26B-A4B" 30))
         (g-ch  (make-f32vector (* n-ctx gH) 0.0))
         (g-wh  (make-f32vector (* wave  gH) 0.0))
         (_     (run-zerocopy-dense-router-all! gdr gcemb n-ctx k-max g-ch))
         (g-drr (run-zerocopy-dense-router-all! gdr gwemb wave  k-max g-wh))
         (_     (close-zerocopy-dense-router! gdr))
         (g-eids (alist-ref g-drr 'eids-u32))
         (g-wts  (alist-ref g-drr 'wts-f32))
         (g-top2 (extract-top2-per-layer g-eids 30 wave k-max (alist-ref g-drr 'n-experts)))
         ;; --- 2. 8D Online Session Spectral Basis `V_32` + ENDOGENOUS SELF-GATE (0 B Aux Router RAM!) ---
         (sb    (build-spectral-bank-from-context! g-gguf "blk.0.ffn_gate_up_exps.weight" gcemb n-ctx 32 4 704))
         (eg    (endogenous-self-gate! sb gwemb g-wts wave k-max
                  escape-thresh-milli: 600 risk-thresh-milli: 700 exit-conf-thresh-milli: 500))
         (dmask (.@ eg dirty-mask-u32))
         (ndirt (.@ eg n-dirty-flagged))
         (econf (.@ eg endo-conf-milli))
         (_     (displayln "[DIM-8 ENDOGENOUS SELF-GATE (0 B Aux RAM!)] wall=" (fmt1 (.@ eg wall-us)) " us"
                           " | mean_esc=" (fmt4 (.@ eg mean-escape)) " max_esc=" (fmt4 (.@ eg max-escape))
                           " | router_H=" (fmt4 (.@ eg mean-router-entropy))
                           " | endo_conf=" econf "/1000 early_exit=" (.@ eg early-exit-admitted)
                           " | auto_OOD_flagged=" ndirt "/" wave " (mask=0x" (number->string dmask 16) ")"))
         ;; Verify 8D Manifold Pass + Orthogonal Zero-Recompute Upgrade on endogenous `dmask`!
         (sref  (bitplane-ref-q4-0-matmul! g-gguf "blk.0.ffn_gate_up_exps.weight" gwemb wave 0 704 n-threads: 1))
         (sfwd  (spectral-manifold-forward! sb 0 gwemb wave))
         (supg  (spectral-orthogonal-upgrade! sb g-gguf "blk.0.ffn_gate_up_exps.weight"
                  0 gwemb (.@ sfwd z-f32) dmask wave (.@ sfwd y-par-f32)))
         (sppm  (slots-rel-ppm (.@ sfwd y-par-f32) (.@ sref y-f32) dmask wave 704 #t))
         (scomp (inexact->exact (floor (.@ sb coeff-compression-x))))
         (_     (close-spectral-bank! sb))
         (_     (displayln "[DIM-8 SPECTRAL DEDUP] comp=" (fmt2 (.@ sb coeff-compression-x)) "x"
                           " | manif=" (fmt2 (.@ sfwd wall-ms)) " ms (0 B cold)"
                           " | ortho_upg=" (fmt2 (.@ supg wall-ms)) " ms"
                           " | parity=" (fmt4 sppm) " ppm (BIT-EXACT!)"))
         ;; --- 3. 5D Bit-Plane 16 KiB Split + Top-K Progressive Refinement ---
         (kbp   "/tmp/idwr_req71_u8d_topk.kbp")
         (_     (bitplane-split-gguf-tensor! g-gguf "blk.0.ffn_gate_up_exps.weight" kbp))
         (evalr 22528)
         (bref  (bitplane-ref-q4-0-matmul! g-gguf "blk.0.ffn_gate_up_exps.weight" gwemb wave 0 evalr n-threads: 8))
         (bp    (open-bitplane-pager! kbp))
         (btk   (bitplane-topk-refine! bp gwemb wave 0 evalr 64 n-threads: 8))
         (_     (close-bitplane-pager! bp))
         (b-am  0) (b-ppm 0.0)
         (_     (let ((ry (.@ bref y-f32)) (tr (.@ btk best-rows-u32)) (tv (.@ btk best-vals-f32)))
                  (let lp-b ((b 0))
                    (when (< b wave)
                      (let ((base (* b evalr)) (br 0) (bv -1e30))
                        (let lp-r ((r 0))
                          (when (< r evalr)
                            (let ((v (f32vector-ref ry (+ base r))))
                              (when (or (= r 0) (> v bv)) (set! bv v) (set! br r)))
                            (lp-r (+ r 1))))
                        (when (= br (u32vector-ref tr b)) (set! b-am (+ b-am 1)))
                        (let ((p (* (/ (abs (- bv (f32vector-ref tv b))) (max (abs bv) 1e-9)) 1000000.0)))
                          (when (> p b-ppm) (set! b-ppm p))))
                      (lp-b (+ b 1))))))
         (bsav  (inexact->exact (round (.@ btk plane1-io-saving-pct))))
         (_     (displayln "[DIM-5 BIT-PLANE TOP-K] Plane-1 saved=" (fmt2 (.@ btk plane1-io-saving-pct)) "%"
                           " | EXACT_ARGMAX=" b-am "/" wave " | top1_parity=" (fmt4 b-ppm) " ppm"))
         ;; --- 4. Prepare Qwen4-35B (29.23 GiB) + 7D Predictive Pager + CBF Dual-Model 42.66 GiB + 6D Endogenous CEGAR ---
         (qtok  (open-gguf-bpe-tokenizer q-gguf))
         (qbuf  (make-s32vector 64 0))
         (nq    (gguf-tok-encode-into! qtok p-in qbuf 64))
         (_     (gguf-tok-close! qtok))
         (qtids (make-u32vector wave 0))
         (_     (let lp ((i 0)) (when (< i wave) (u32vector-set! qtids i (max 0 (s32vector-ref qbuf (modulo i nq)))) (lp (+ i 1)))))
         (qeh   (open-zerocopy-embd-head! q-gguf))
         (qe0   (zerocopy-embd-lookup-wave! qeh qtids))
         (qH    (alist-ref qe0 'hidden-dim))
         (qemb  (make-f32vector (* wave qH) 0.0))
         (_     (zerocopy-embd-lookup-wave! qeh qtids qemb))
         (_     (close-zerocopy-embd-head! qeh))
         (qdr   (open-zerocopy-dense-router! q-gguf "Qwen4-35B-A3B" 40))
         (qhout (make-f32vector (* wave qH) 0.0))
         (q-drr (run-zerocopy-dense-router-all! qdr qemb wave k-max qhout))
         (_     (close-zerocopy-dense-router! qdr))
         (q-eids (alist-ref q-drr 'eids-u32))
         (q-wts  (alist-ref q-drr 'wts-f32))
         (q-top2 (extract-top2-per-layer q-eids 40 wave k-max (alist-ref q-drr 'n-experts)))
         (hitv  (make-u32vector 1 0)) (msv (make-f64vector 1 0.0))
         (q-pgr (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached q-gguf q-kidx 512 16))) _pg))
         ;; 7D Predictive Lookahead Pager on Qwen4-35B 40L
         (q-pp  (predictive-pager-benchmark! q-pgr q-eids 40 wave k-max lookahead-layers: 2 max-cold-per-layer: 3))
         (pmc   (inexact->exact (round (.@ q-pp mincore-after-prefetch-pct))))
         (_     (displayln "[DIM-7 PREDICTIVE PAGER] Qwen4 40L mincore=" (fmt1 (.@ q-pp mincore-after-prefetch-pct)) "%"
                           " | blind=" (fmt2 (.@ q-pp blind-fault-ms)) " ms -> pred=" (fmt2 (.@ q-pp predictive-fault-ms)) " ms"
                           " | evicted=" (.@ q-pp evicted-cold-pages) " pages"))
         ;; Open Qwen4-35B (29.23 GiB) -> Endogenous Early-Exit @ 24/40L -> Park -> CBF Breathe -> Open Gemma-4-26B (13.43 GiB)!
         (q-sw  (open-spine-lda-wavefront! q-pgr "Qwen4-35B-A3B" 40 wave k-max 2))
         (_     (let lp ((L 0)) (when (< L 40) (pin-layer-spine! q-sw L (vector-ref q-top2 L)) (lp (+ L 1)))))
         (q-ctr (make-depth-width-controller q-sw 40 24 500))
         ;; Notice: `econf` comes straight from our ENDOGENOUS SELF-GATE (NO OpenJev-4B)!
         (q-ee  (run-depth-gated-from-embd! q-ctr qemb q-eids q-wts k-max 2 900 4 SLDA-ALIGN-L2-LDA econf #t))
         (q-l   (alist-ref q-ee 'final-layer-idx))
         (q-par (alist-ref q-ee 'final-parity))
         (q-pk  (make-f32vector (* wave qH) 0.0))
         (_     (continuation-park! q-sw q-l q-par q-pk))
         (_     (let ((n (f32vector-length q-pk)))
                  (let lp ((i 0)) (when (< i n) (f32vector-set! q-pk i (+ (f32vector-ref q-pk i) (f32vector-ref qhout i))) (lp (+ i 1))))))
         (cbf   (cbf-admit-or-breathe! q-sw 220 340 min-headroom-mb: 4096))
         (g-pgr (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached g-gguf g-kidx 512 16))) _pg))
         (g-sw  (open-spine-lda-wavefront! g-pgr "Gemma-4-26B-A4B" 30 wave k-max 2))
         (_     (let lp ((L 0)) (when (< L 30) (pin-layer-spine! g-sw L (vector-ref g-top2 L)) (lp (+ L 1)))))
         (mdual (memory-audit-4metric g-sw))
         (dphys (alist-ref mdual 'phys-footprint-mb))
         (dres  (alist-ref mdual 'resident-mb))
         (dmtl  (alist-ref mdual 'mtl-alloc-mb))
         (dhr   (alist-ref mdual 'darwin-headroom-mb))
         ;; 6D CEGAR Surgical Tail Escalation driven by endogenous `dmask` while BOTH 42.66 GiB models stay live!
         (q-ft  (cegar-microslice-resume! q-sw q-pk #xFFFFFFFF q-eids q-wts
                  k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6 align-mode: SLDA-ALIGN-L2-LDA
                  start-layer: q-l end-layer: 40 full-wave-tokens: wave))
         (q-cg  (cegar-microslice-resume! q-sw q-pk dmask q-eids q-wts
                  k-max: k-max k-min: 2 tau-milli: 900 max-cold: 2 align-mode: SLDA-ALIGN-L2-LDA
                  start-layer: q-l end-layer: 40 full-wave-tokens: wave))
         (q-pr  (make-clean-spine-parity-routes q-eids q-wts q-top2 dmask 40 wave k-max))
         (q-p32 (cegar-microslice-resume! q-sw q-pk #xFFFFFFFF (car q-pr) (cdr q-pr)
                  k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6 align-mode: SLDA-ALIGN-L2-LDA
                  start-layer: q-l end-layer: 40 full-wave-tokens: wave))
         (q-pd  (cegar-microslice-resume! q-sw q-pk dmask (car q-pr) (cdr q-pr)
                  k-max: k-max k-min: 2 tau-milli: 900 max-cold: 6 align-mode: SLDA-ALIGN-L2-LDA
                  start-layer: q-l end-layer: 40 full-wave-tokens: wave))
         (q-dpp (slots-rel-ppm (.@ q-p32 merged-f32) (.@ q-pd merged-f32) dmask wave qH #t))
         (q-red (inexact->exact (round (* 100.0 (/ (- (.@ q-ft cold-mmaps) (.@ q-cg cold-mmaps)) (.@ q-ft cold-mmaps))))))
         (_     (close-spine-lda-wavefront! g-sw)) (_ (idwr-pager-close! g-pgr))
         (_     (close-spine-lda-wavefront! q-sw)) (_ (idwr-pager-close! q-pgr))
         (tot-nan (+ (.@ eg nan-inf) (.@ sfwd nan-inf) (.@ supg nan-inf) (.@ btk nan-inf)
                     (.@ q-pp nan-inf) (.@ q-cg nan-inf)))
         (eg-us (max 1 (inexact->exact (round (.@ eg wall-us)))))
         (ok71  (mesh-runtime-contract-admitted?
                  0 (.@ eg aux-router-ram-mb) eg-us ndirt wave
                  2 dphys dmtl dhr
                  (inexact->exact (round (.@ q-cg clean-max-diff-ppm)))
                  (inexact->exact (round q-dpp))
                  q-red bsav b-am (inexact->exact (round b-ppm))
                  scomp (inexact->exact (round sppm)) pmc tot-nan)))
    (displayln "[DIM-1..4+6+7 DUAL 42.66 GiB + ENDOGENOUS CEGAR] phys=" dphys " MiB res=" dres
               " MiB mtl=" dmtl " MiB headroom=" dhr " MiB | cold_red=" q-red "%"
               " clean_freeze=" (fmt2 (.@ q-cg clean-max-diff-ppm)) " ppm dirty_hw=" (fmt2 q-dpp) " ppm")
    (displayln "[GRAND UNIFICATION REQ-IDWR-71] req71=" ok71
               " aux_ram=" (.@ eg aux-router-ram-mb) " MiB (0 OpenJev-4B!)"
               " nan=" tot-nan)
    (unless (and ok71 (.@ cbf admitted?) (= tot-nan 0))
      (error "REQ-IDWR-71 Grand Unification assertion failed!" (list ok71: ok71 ndirt: ndirt dphys: dphys dmtl: dmtl)))
    (displayln "HARNESS-OK")))

(run-req71-unified-8d-suite!)
