;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/gguf-real-submodel
;;; Feature:   Pure-Scheme Real-GGUF Frontier Submodel Hydration & Sediment Loader
;;;
;;; Streams authentic quantized weights directly from local frontier GGUF models
;;; (`Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf`, `Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf`,
;;; `openjev-4b/backbone-q4_0.gguf`) via `gguf-mmap-store` + `tensor-wire-codec`,
;;; hydrates executable `model-objects` GQA+MoE submodels and `physical-elastic-moe-store`
;;; slabs from real model weights, and parses recorded `nd13-topic-sediment.sexp`
;;; routing distributions. Zero C/FFI, strictly typed, `< 320` LOC.

(import :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (only-in :tao3k/kontinuum/std/ops/tensor-ops matvec-f32!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-call-with-input-file)
        "./elastic-slab-kernels.ss")

(export
  (struct-out real-gguf-expert-triad)
  (struct-out real-gguf-expert-fidelity)
  gguf-tensor-slice-admissible?
  gguf-ggml-type->kont-dtype
  gguf-read-real-matrix-slice
  gguf-read-real-expert-triad
  gguf-measure-real-expert-elastic-fidelity
  gguf-hydrate-real-gqa-moe-submodel
  gguf-load-real-routing-sediment)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct real-gguf-expert-triad
  ((layer-idx      : :fixnum)
   (expert-id      : :fixnum)
   (hdim           : :fixnum)
   (moed           : :fixnum)
   (gate           : :f32vector)
   (up             : :f32vector)
   (down           : :f32vector)
   (raw-gguf-bytes : :fixnum)
   (fp32-bytes     : :fixnum))
  transparent: #t
  final: #t)

(defstruct real-gguf-expert-fidelity
  ((layer-idx      : :fixnum)
   (expert-id      : :fixnum)
   (hdim           : :fixnum)
   (moed           : :fixnum)
   (eora-rank      : :fixnum)
   (fp32-bytes     : :fixnum)
   (raw-gguf-bytes : :fixnum)
   (elastic-bytes  : :fixnum)
   (ram-saved-pct  : :flonum)
   (cos-sim        : :flonum)
   (rel-l2-err     : :flonum))
  transparent: #t
  final: #t)

;; Overflow-free slice guard verified in Lean 4 & CBMC.
(def (gguf-tensor-slice-admissible? (off : :integer) (len : :integer) (shard : :integer)) => :boolean
  (and (>= off 0) (> len 0) (<= off shard) (<= len (- shard off))))

(def (gguf-ggml-type->kont-dtype (g : :fixnum)) => :fixnum
  (cond
    ((fx= g 0)  +dtype-f32+)
    ((fx= g 1)  +dtype-f16+)
    ((fx= g 2)  +dtype-q4-0+)
    ((fx= g 8)  +dtype-q8-0+)
    ((fx= g 12) +dtype-q4-k-m+)
    ((fx= g 14) +dtype-q6-k+)
    ((fx= g 30) +dtype-bf16+)
    ((fx= g 34) +dtype-ptq1-0+)
    (else +dtype-f32+)))

(def (%row-bytes (ggml-t : :fixnum) (cols : :fixnum)) => :fixnum
  (case ggml-t
    ((0)  (fx* cols 4))
    ((1)  (fx* cols 2))
    ((2)  (fx* (fxquotient cols 32) 18))
    ((8)  (fx* (fxquotient cols 32) 34))
    ((12) (fx* (fxquotient cols 256) 144))
    ((14) (fx* (fxquotient cols 256) 210))
    ((30) (fx* cols 2))
    (else (fx* cols 4))))

;; Reads `[row-start .. row-start + rows)` from a 2D or 3D GGUF tensor at expert slice `e-slice`.
(def (gguf-read-real-matrix-slice store (tname : :string) (e-slice : :fixnum)
                                  (row-start : :fixnum) (rows : :fixnum))
  (%read-slice-clean store tname e-slice row-start rows))

(def (%read-slice-clean store (tname : :string) (e-slice : :fixnum) (row-start : :fixnum) (rows : :fixnum))
  (let ((ti (gguf-mmap-store-tensor-info store tname)))
    (if (not ti)
      (values #f 0)
      (let-values (((_path _abs-off gtype total-bytes) (gguf-mmap-store-tensor-span store tname)))
        (let* ((cols     (u64vector-ref ti 1))
               (d1       (u64vector-ref ti 2))
               (rb       (%row-bytes gtype cols))
               (exp-b    (* d1 rb))
               (byte-off (+ (* e-slice exp-b) (* row-start rb)))
               (nbytes   (* rows rb))
               (dt       (gguf-ggml-type->kont-dtype gtype)))
          (unless (gguf-tensor-slice-admissible? byte-off nbytes total-bytes)
            (error "gguf-read-real-matrix-slice: slice out of tensor bounds"
                   tname e-slice row-start rows byte-off nbytes total-bytes))
          (let ((raw (make-u8vector nbytes 0)))
            (let ((rc (gguf-mmap-store-read-bytes! store tname byte-off raw nbytes)))
              (unless (fx= rc 0)
                (error "gguf-read-real-matrix-slice: read failed" tname rc)))
            (values (decode-u8-matrix-f32 raw 0 dt rows cols) nbytes)))))))

;; Reads one real MoE expert `(gate, up, down)` from Qwen4 split or Gemma4 fused `gate_up` GGUF tensors.
(def (gguf-read-real-expert-triad store (layer-idx : :fixnum) (expert-id : :fixnum))
  => real-gguf-expert-triad
  (let* ((pfx   (string-append "blk." (number->string layer-idx) "."))
         (nm-gu (string-append pfx "ffn_gate_up_exps.weight"))
         (nm-g  (string-append pfx "ffn_gate_exps.weight"))
         (nm-u  (string-append pfx "ffn_up_exps.weight"))
         (nm-d  (string-append pfx "ffn_down_exps.weight")))
    (if (gguf-mmap-store-has-tensor? store nm-gu)
      ;; Gemma-4 fused `ffn_gate_up_exps.weight`: `[hdim, 2*moed, nexp]`
      (let* ((ti-gu (gguf-mmap-store-tensor-info store nm-gu))
             (hdim  (u64vector-ref ti-gu 1))
             (moed  (fxquotient (u64vector-ref ti-gu 2) 2)))
        (let-values (((wg bg) (%read-slice-clean store nm-gu expert-id 0 moed))
                     ((wu bu) (%read-slice-clean store nm-gu expert-id moed moed))
                     ((wd bd) (%read-slice-clean store nm-d  expert-id 0 hdim)))
          (make-real-gguf-expert-triad
            layer-idx expert-id hdim moed wg wu wd (+ bg bu bd) (* 3 hdim moed 4))))
      ;; Qwen4 split `ffn_gate_exps` + `ffn_up_exps` + `ffn_down_exps`
      (let* ((ti-g (gguf-mmap-store-tensor-info store nm-g))
             (hdim (u64vector-ref ti-g 1))
             (moed (u64vector-ref ti-g 2)))
        (let-values (((wg bg) (%read-slice-clean store nm-g expert-id 0 moed))
                     ((wu bu) (%read-slice-clean store nm-u expert-id 0 moed))
                     ((wd bd) (%read-slice-clean store nm-d expert-id 0 hdim)))
          (make-real-gguf-expert-triad
            layer-idx expert-id hdim moed wg wu wd (+ bg bu bd) (* 3 hdim moed 4)))))))

;; Measures authentic `Q2_0_EMMU + EoRA` compression ratio and output fidelity on a real GGUF expert.
(def (gguf-measure-real-expert-elastic-fidelity (tri : real-gguf-expert-triad)
                                                (x-in : :f32vector)
                                                rank:  (rank : :fixnum := 2)
                                                iters: (iters : :fixnum := 3))
  => real-gguf-expert-fidelity
  (using (tr tri :- real-gguf-expert-triad)
    (let* ((hdim tr.hdim) (moed tr.moed)
           (qg (pack-matrix-q2-0-emmu tr.gate 0 moed hdim))
           (qu (pack-matrix-q2-0-emmu tr.up   0 moed hdim))
           (qd (pack-matrix-q2-0-emmu tr.down 0 hdim moed))
           (y-ref (make-f32vector moed 0.0))
           (y-q2  (make-f32vector moed 0.0))
           (svx   (make-f32vector (fxmax 1 rank) 0.0)))
      (fit-eora-residual! qg tr.gate 0 rank iters: iters)
      (fit-eora-residual! qu tr.up   0 rank iters: iters)
      (fit-eora-residual! qd tr.down 0 rank iters: iters)
      (matvec-f32! tr.gate x-in y-ref moed hdim)
      (q2-eora-matvec-f32! qg x-in y-q2 svx)
      (let lp ((i 0) (dot 0.0) (na 0.0) (nb 0.0) (de 0.0))
        (if (fx>= i moed)
          (let* ((cos (if (and (fl> na 0.0) (fl> nb 0.0))
                        (fl/ dot (flsqrt (fl* na nb)))
                        1.0))
                 (rl2 (if (fl> na 0.0) (flsqrt (fl/ de na)) 0.0))
                 (el-b (+ (elastic-slab-matrix-live-bytes qg)
                          (elastic-slab-matrix-live-bytes qu)
                          (elastic-slab-matrix-live-bytes qd)))
                 (saved (fl* 100.0 (fl- 1.0 (fl/ (exact->inexact el-b)
                                                 (exact->inexact tr.fp32-bytes))))))
            (make-real-gguf-expert-fidelity
              tr.layer-idx tr.expert-id hdim moed rank
              tr.fp32-bytes tr.raw-gguf-bytes el-b saved cos rl2))
          (let* ((a (f32vector-ref y-ref i))
                 (b (f32vector-ref y-q2 i))
                 (d (fl- a b)))
            (lp (fx+ i 1) (fl+ dot (fl* a b)) (fl+ na (fl* a a))
                (fl+ nb (fl* b b)) (fl+ de (fl* d d)))))))))

;; Crops leading `(sub-rows x sub-cols)` submatrix from a real `(src-rows x src-cols)` matrix.
(def (%crop-f32-matrix (src : :f32vector) (src-cols : :fixnum) (sub-rows : :fixnum) (sub-cols : :fixnum))
  => :f32vector
  (let ((dst (make-f32vector (fx* sub-rows sub-cols) 0.0)))
    (let rlp ((r 0))
      (when (fx< r sub-rows)
        (let ((so (fx* r src-cols)) (do (fx* r sub-cols)))
          (let clp ((c 0))
            (when (fx< c sub-cols)
              (f32vector-set! dst (fx+ do c) (f32vector-ref src (fx+ so c)))
              (clp (fx+ c 1)))))
        (rlp (fx+ r 1))))
    dst))

(def (%crop-f32-vec (src : :f32vector) (n : :fixnum)) => :f32vector
  (let ((dst (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! dst i (f32vector-ref src i))
        (lp (fx+ i 1))))
    dst))

;; Hydrates a runnable GQA+MoE submodel backed directly by real GGUF attention + MoE weights.
(def (gguf-hydrate-real-gqa-moe-submodel (gguf-path : :string)
                                         layer-indices:  (layer-idxs : :list := '(0 3))
                                         expert-ids:     (eids : :list := '(0 1 2 3 4 5 6 7))
                                         sub-hdim:       (sub-h : :fixnum := 256)
                                         sub-moed:       (sub-m : :fixnum := 256)
                                         n-heads:        (nh : :fixnum := 4)
                                         n-kv-heads:     (nkv : :fixnum := 2)
                                         topk:           (topk : :fixnum := 2)
                                         vocab-rows:     (vsz : :fixnum := 256)
                                         tokens-per-blk: (tpb : :fixnum := 16))
  (let ((st (gguf-mmap-store-open gguf-path)))
    (unless st (error "gguf-hydrate-real-gqa-moe-submodel: failed to open GGUF" gguf-path))
    (try
      (let* ((nl   (length layer-idxs))
             (nexp (length eids))
             (hd   (fxquotient sub-h nh))
             (kvdm (fx* nkv hd))
             (m    (model-create-gqa-moe nl sub-h nh nkv 0 nexp topk sub-m 0 vsz tpb 20260001))
             (lvec (model-prop m 'layers)))
        (let-values (((te _tb) (%read-slice-clean st "token_embd.weight" 0 0 vsz)))
          (when te
            (let* ((ti-te (gguf-mmap-store-tensor-info st "token_embd.weight"))
                   (full-h (u64vector-ref ti-te 1))
                   (cte (%crop-f32-matrix te full-h vsz sub-h)))
              (model-set-prop! m 'tok-embed cte)
              (model-set-prop! m 'lm-head cte))))
        (let llp ((ls layer-idxs) (li 0))
          (when (pair? ls)
            (let* ((gl  (car ls))
                   (lw  (vector-ref lvec li))
                   (pfx (string-append "blk." (number->string gl) ".")))
              (let-values (((an _b1) (%read-slice-clean st (string-append pfx "attn_norm.weight") 0 0 1))
                           ((fn _b2) (%read-slice-clean st (string-append pfx "ffn_norm.weight")  0 0 1))
                           ((qn _b3) (%read-slice-clean st (string-append pfx "attn_q_norm.weight") 0 0 1))
                           ((kn _b4) (%read-slice-clean st (string-append pfx "attn_k_norm.weight") 0 0 1)))
                (when an (set! (layer-weights-rms-att lw) (%crop-f32-vec an sub-h)))
                (when fn (set! (layer-weights-rms-ffn lw) (%crop-f32-vec fn sub-h)))
                (when qn (set! (layer-weights-q-norm lw) (%crop-f32-vec qn hd))
                         (model-set-prop! m 'has-qk-norm 1))
                (when kn (set! (layer-weights-k-norm lw) (%crop-f32-vec kn hd))
                         (model-set-prop! m 'has-qk-norm 1)))
              (when (gguf-mmap-store-has-tensor? st (string-append pfx "attn_q.weight"))
                (let* ((ti-q (gguf-mmap-store-tensor-info st (string-append pfx "attn_q.weight")))
                       (full-h (u64vector-ref ti-q 1)))
                  (let-values (((wq _bq) (%read-slice-clean st (string-append pfx "attn_q.weight") 0 0 sub-h))
                               ((wk _bk) (%read-slice-clean st (string-append pfx "attn_k.weight") 0 0 kvdm))
                               ((wv _bv) (%read-slice-clean st (string-append pfx "attn_v.weight") 0 0 kvdm))
                               ((wo _bo) (%read-slice-clean st (string-append pfx "attn_output.weight") 0 0 sub-h)))
                    (when wq (set! (layer-weights-wq lw) (%crop-f32-matrix wq full-h sub-h sub-h)))
                    (when wk (set! (layer-weights-wk lw) (%crop-f32-matrix wk full-h kvdm  sub-h)))
                    (when wv (set! (layer-weights-wv lw) (%crop-f32-matrix wv full-h kvdm  sub-h)))
                    (when wo
                      (let ((wo-cols (u64vector-ref (gguf-mmap-store-tensor-info st (string-append pfx "attn_output.weight")) 1)))
                        (set! (layer-weights-wo lw) (%crop-f32-matrix wo wo-cols sub-h sub-h)))))))
              (when (gguf-mmap-store-has-tensor? st (string-append pfx "ffn_gate_inp.weight"))
                (let* ((ti-r (gguf-mmap-store-tensor-info st (string-append pfx "ffn_gate_inp.weight")))
                       (full-h (u64vector-ref ti-r 1))
                       (r-out  (make-f32vector (fx* nexp sub-h) 0.0)))
                  (let rlp ((es eids) (ei 0))
                    (when (pair? es)
                      (let-values (((row _br) (%read-slice-clean st (string-append pfx "ffn_gate_inp.weight") 0 (car es) 1)))
                        (when row
                          (let clp ((c 0))
                            (when (fx< c sub-h)
                              (f32vector-set! r-out (fx+ (fx* ei sub-h) c) (f32vector-ref row c))
                              (clp (fx+ c 1))))))
                      (rlp (cdr es) (fx+ ei 1))))
                  (set! (layer-weights-moe-router lw) r-out)))
              (let ((all-g (make-f32vector (fx* nexp (fx* sub-m sub-h)) 0.0))
                    (all-u (make-f32vector (fx* nexp (fx* sub-m sub-h)) 0.0))
                    (all-d (make-f32vector (fx* nexp (fx* sub-h sub-m)) 0.0))
                    (gsz   (fx* sub-m sub-h))
                    (dsz   (fx* sub-h sub-m)))
                (let elp ((es eids) (ei 0))
                  (when (pair? es)
                    (let* ((tri (gguf-read-real-expert-triad st gl (car es)))
                           (cg  (%crop-f32-matrix (real-gguf-expert-triad-gate tri) (real-gguf-expert-triad-hdim tri) sub-m sub-h))
                           (cu  (%crop-f32-matrix (real-gguf-expert-triad-up tri)   (real-gguf-expert-triad-hdim tri) sub-m sub-h))
                           (cd  (%crop-f32-matrix (real-gguf-expert-triad-down tri) (real-gguf-expert-triad-moed tri) sub-h sub-m))
                           (go  (fx* ei gsz)) (do (fx* ei dsz)))
                      (let cp ((k 0)) (when (fx< k gsz) (f32vector-set! all-g (fx+ go k) (f32vector-ref cg k)) (f32vector-set! all-u (fx+ go k) (f32vector-ref cu k)) (cp (fx+ k 1))))
                      (let cp ((k 0)) (when (fx< k dsz) (f32vector-set! all-d (fx+ do k) (f32vector-ref cd k)) (cp (fx+ k 1)))))
                    (elp (cdr es) (fx+ ei 1))))
                (set! (layer-weights-moe-w-gate lw) all-g)
                (set! (layer-weights-moe-w-up lw)   all-u)
                (set! (layer-weights-moe-w-down lw) all-d)))
            (llp (cdr ls) (fx+ li 1))))
        (model-recompute-slab-layout! m)
        m)
      (finally
        (gguf-mmap-store-close! st)))))

;; Parses `nd13-topic-sediment.sexp` into a list of `(topic-id . layer-histograms)`.
(def (gguf-load-real-routing-sediment (sexp-path : :string)) => :list
  (if (not (host-storage-file-exists? sexp-path))
    '()
    (let ((form (host-storage-call-with-input-file sexp-path read)))
      (if (and (pair? form) (eq? (car form) 'kont-nd13-topic-sediment)
               (>= (length form) 10) (list? (list-ref form 9)))
        (map (lambda (entry)
               (cons (car entry) (list-ref entry 4)))
             (list-ref form 9))
        '()))))
