;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared `s-tile-lang +cuda` Multi-Session / Multi-Session-Spec FFN, MoE,
;;; Shared-Expert (`INT8 TC m16n8k32`), Holographic MoE Co-Router (`prefix-in cert.`),
;;; Logit Entropy Sensor, and Conformal `VCE-2` LM-Head Tape Emitter
;;; (`runtime/inference-engine/features/cuda/multisess-ffn-emit.ss`).
;;;
;;; ZERO raw C strings, ZERO duplicated POO control wrappers: consumes existing
;;; `s-tile-lang` (`stl.`), `s-tile-lang +cuda` (`stl-cuda.`), `InformationCertificate.`
;;; (`cert.`), and existing 5-backend portable ASTs (`holo-ast.`, `ent-ast.`, `s32-ast.`)
;;; strictly via `prefix-in`.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-f32-le! u8-ref-u32-le u8-ref-f32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate cert.)
        (only-in "./gguf-reader.ss" cuda-gguf-tensor-dims cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine-out-w-buf cuda-whole-model-engine-out-norm-buf
                 cuda-whole-model-engine-vce-bufs)
        (only-in "./ast/vce2-batch-spec.ss" cuda-vce2-batch-emit-lmhead!)
        (only-in "./spec-prefill.ss"
                 cuda-whole-model-spec-ctx-vce-batch-psos cuda-whole-model-spec-ctx-vce-batch-bufs
                 cuda-whole-model-spec-ctx-vce-tau-mnats cuda-whole-model-spec-ctx-vce-max-surv))

(export cuda-multisess-f32->u32
        cuda-multisess-model-cfg
        cuda-multisess-alloc-holo-bufs!
        cuda-multisess-write-holo-ctrl!
        cuda-multisess-read-holo-stats
        cuda-multisess-read-entropy-stats
        cuda-multisess-select-q80-psos
        cuda-multisess-select-q80-plan
        cuda-multisess-emit-layer-ffn!
        cuda-multisess-emit-lmhead!)

(declare (block) (standard-bindings) (extended-bindings))

(def (cuda-multisess-f32->u32 x)
  (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def (cuda-multisess-model-cfg idx)
  (let* ((meta (cuda-gguf-index-meta idx)) (tmap (cuda-gguf-index-tensors idx))
         (arch (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp   (lambda (k d) (or (hash-get meta (string-append arch "." k)) d))))
    (vector (mp "block_count" 40) (mp "embedding_length" 2048) (mp "attention.head_count" 16)
            (mp "attention.head_count_kv" 2) (mp "attention.key_length" 256) (mp "rope.dimension_count" 64)
            (exact->inexact (mp "rope.freq_base" 10000000.0)) (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6))
            (mp "expert_count" 256) (mp "expert_used_count" 8) (mp "expert_feed_forward_length" 512)
            (mp "expert_shared_feed_forward_length" 512) (mp "ssm.group_count" 16) (mp "ssm.time_step_rank" 32)
            (mp "ssm.state_size" 128) (cadr (cuda-gguf-tensor-dims (hash-ref tmap "output.weight"))))))

;; Allocate lightweight in-silicon Holographic MoE Co-Router + Live Entropy buffers
;; (`~10 KiB` total VRAM!). Vector: `#(b-masks b-plan b-stats b-ctrl nl b-ent b-mrg b-estats)`.
(def (cuda-multisess-alloc-holo-bufs! dev (nl : :fixnum) (max-s : :fixnum))
  (let* ((al (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0)))
                           (unless (fx>= b 0) (error "cuda-multisess-alloc-holo-bufs!: alloc failed" n b)) b)))
         (mask-b  (* 3 nl 8 8))
         (plan-b  1120)
         (stat-b  (* (+ 8 nl) 4))
         (b-masks (al mask-b))
         (b-plan  (al plan-b))
         (b-stats (al stat-b))
         (b-ctrl  (al 16))
         (b-ent   (al (* (max 64 max-s) 4)))
         (b-mrg   (al (* (max 64 max-s) 4)))
         (b-estat (al 32)))
    (blind-gpu-dev-write-buf! dev b-masks 0 (make-u8vector mask-b 0) mask-b)
    (blind-gpu-dev-write-buf! dev b-plan  0 (make-u8vector plan-b 0) plan-b)
    (blind-gpu-dev-write-buf! dev b-stats 0 (make-u8vector stat-b 0) stat-b)
    (blind-gpu-dev-write-buf! dev b-ctrl  0 (make-u8vector 16 0) 16)
    (blind-gpu-dev-write-buf! dev b-estat 0 (make-u8vector 32 0) 32)
    (vector b-masks b-plan b-stats b-ctrl nl b-ent b-mrg b-estat)))

;; Zero-recompile in-place GPU certificate morph (`16 B` write to `ctrl_buf`).
;; Consumes existing POO `InformationCertificate.` strictly via `prefix-in cert.`.
(def (cuda-multisess-write-holo-ctrl! dev hbufs cert-obj
                                      spine-rows: (spine-r : :fixnum := 1)
                                      allow-linear?: (allow-lin? : :boolean := #t)
                                      slc-ring?: (slc-on? : :boolean := #t)
                                      holo-org?: (holo-on? : :boolean := #f))
  (let* ((nl      (vector-ref hbufs 4))
         (a-q16   (cert.cert-moe-corouting-alpha-q16 cert-obj))
         (min-q16 (cert.cert-moe-corouting-mass-floor-q16 cert-obj))
         (flags   (bitwise-ior (if holo-on? 1 0)
                               (if allow-lin? 2 0)
                               (if slc-on? 4 0)
                               (arithmetic-shift (bitwise-and nl 65535) 8)))
         (u8      (u32s->u8v-le (list a-q16 (max 1 spine-r) flags min-q16))))
    (blind-gpu-dev-write-buf! dev (vector-ref hbufs 3) 0 u8 16)
    (values a-q16 min-q16)))

;; Read GPU-side Holographic Co-Router atomic telemetry `[raw_uniq kept_uniq org_kept slc_kept rescues]`.
(def (cuda-multisess-read-holo-stats dev hbufs)
  (let ((u8 (make-u8vector 32 0)))
    (blind-gpu-dev-read-buf! dev (vector-ref hbufs 2) 0 u8 32)
    (vector (u8-ref-u32-le u8 0) (u8-ref-u32-le u8 4) (u8-ref-u32-le u8 8)
            (u8-ref-u32-le u8 12) (u8-ref-u32-le u8 16))))

;; Read GPU-side `kont_logit_entropy_b` live telemetry `[mean_ent_nats min_margin_nats]`.
(def (cuda-multisess-read-entropy-stats dev hbufs (B-sz : :fixnum))
  (let* ((n  (max 1 (min 64 B-sz)))
         (be (make-u8vector (* n 4) 0)) (bm (make-u8vector (* n 4) 0)))
    (blind-gpu-dev-read-buf! dev (vector-ref hbufs 5) 0 be (* n 4))
    (blind-gpu-dev-read-buf! dev (vector-ref hbufs 6) 0 bm (* n 4))
    (let lp ((i 0) (se 0.0) (mm 1e9))
      (if (fx>= i n)
        (vector (/ se (exact->inexact n)) (if (>= mm 1e8) 0.0 mm))
        (let ((ev (u8-ref-f32-le be (* i 4))) (mv (u8-ref-f32-le bm (* i 4))))
          (lp (fx+ i 1) (+ se ev) (min mm mv)))))))

;; Backward-compatible 5-value selector (`f4-pso q8-pso rt-pso gy-q rpc`).
(def (cuda-multisess-select-q80-psos (M : :fixnum) phys psos pgps)
  (let* ((gy4  (fxquotient (fx+ M 3) 4))
         (gy8  (fxquotient (fx+ M 7) 8))
         (gy16 (fxquotient (fx+ M 15) 16))
         (tile (stl-cuda.cuda-select-multisess-q80-tile M phys)))
    (case tile
      ((m16) (values (vector-ref pgps 11) (vector-ref pgps 12) (vector-ref pgps 13) gy16 4))
      ((m8)  (values (vector-ref pgps 8)  (vector-ref pgps 9)  (vector-ref pgps 10) gy8  4))
      (else  (values (vector-ref psos 4)  (vector-ref psos 2)  (vector-ref psos 14) gy4  4)))))

;; Full CLOS-MOP Q8_0 dispatch selector (`Q8_0WeightFormat. x CudaTileLowering.`):
;; returns `(values f4-p q8-p rt-p gy-q rpc bx-q by-q gy-rt)` selecting
;; `kont_stile_tc_int8_*` (`rpc=16, bx=128, by=1, gy=ceil(M/24)`) for `M >= 5`!
(def (cuda-multisess-select-q80-plan (M : :fixnum) phys psos pgps)
  (let* ((reg  (cond ((fx<= M 8) stl.BatchSmallM8Regime.)
                     ((fx<= M 16) stl.BatchMediumM16Regime.)
                     (else stl.BatchWideM24Regime.)))
         (plan (stl.resolve-linear-dispatch-plan/cached
                 stl-cuda.CudaTileLowering. stl.Q8_0WeightFormat. reg 2048 2048 M #f 0))
         (tc?  (and (eq? (stl.tile-linear-dispatch-plan-strategy plan) 'tc-int8-m16n8k32)
                    (fx>= (vector-length pgps) 20)
                    (fx>= (vector-ref pgps 16) 0)
                    (fx>= (vector-ref pgps 17) 0)))
         (gy4  (fxquotient (fx+ M 3) 4))
         (gy8  (fxquotient (fx+ M 7) 8))
         (gy16 (fxquotient (fx+ M 15) 16))
         (gy32 (fxquotient (fx+ M 31) 32))
         (tile (stl-cuda.cuda-select-multisess-q80-tile M phys))
         (rt-p (case tile ((m16) (vector-ref pgps 13)) ((m8) (vector-ref pgps 10)) (else (vector-ref psos 14))))
         (gy-r (case tile ((m16) gy16) ((m8) gy8) (else gy4))))
    (if tc?
      (values (vector-ref pgps 16) (vector-ref pgps 17) rt-p gy32 16 128 1 gy-r)
      (let-values (((f4 q8 rt gy rpc) (cuda-multisess-select-q80-psos M phys psos pgps)))
        (values f4 q8 rt gy rpc 32 4 gy)))))

;; Emit post-attention RMSNorm + Router/TopK + In-Band Holographic MoE Co-Router +
;; INT8 TC Shared-Expert + Grouped MoE (`B = 1..24`, skipping `TopW == 0` pruned cold slots!).
(def (cuda-multisess-emit-layer-ffn! emit! emit-raw! wref pgps B G
                                     rt-p gy-rt (rpc : :fixnum) (M : :fixnum) (H : :fixnum) (nexp : :fixnum) (topk : :fixnum)
                                     (mffn : :fixnum) (sffn : :fixnum) (eps-u : :integer)
                                     (mgu-str : :integer) (mdn-str : :integer) (grp-q5k? : :boolean)
                                     layer-idx: (lidx : :fixnum := 0)
                                     holo-bufs: (hbufs : :t := #f)) => :void
  (let* ((b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2))
         (b-rlog (vector-ref B 11)) (b-tids (vector-ref B 12)) (b-tw (vector-ref B 13))
         (b-shg (vector-ref B 14)) (b-mact (vector-ref B 15)) (b-sact (vector-ref B 16))
         (b-ucnt (vector-ref G 0)) (b-ueid (vector-ref G 1)) (b-uscnt (vector-ref G 2))
         (b-usl  (vector-ref G 3)) (b-mout (vector-ref G 4))
         (gy4 (fxquotient (fx+ M 3) 4)) (gy8 (fxquotient (fx+ M 7) 8))
         (gy16 (fxquotient (fx+ M 15) 16)) (gy24 (fxquotient (fx+ M 23) 24)) (gy32 (fxquotient (fx+ M 31) 32))
         (nslots (* M topk))
         (rtr24? (and (fx>= M 5) (fx<= M 32) (fx>= (vector-length pgps) 32) (fx>= (vector-ref pgps 31) 0)))
         (sh-m8? (and (fx>= M 4) (fx<= M 32) (fx>= (vector-length pgps) 33) (fx>= (vector-ref pgps 32) 0)))
         (tc-sh? (and (fx>= M 4) (fx>= (vector-length pgps) 20)
                      (fx>= (vector-ref pgps 18) 0) (fx>= (vector-ref pgps 19) 0)))
         (holo-fast? (and hbufs (fx>= M 4) (fx<= nexp 256) (fx>= (vector-length pgps) 42) (fx>= (vector-ref pgps 41) 0)))
         (holo?  (and hbufs (fx>= M 4) (fx>= (vector-length pgps) 23) (fx>= (vector-ref pgps 22) 0))))
    (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8))
           (list (list 4 (u32s->u8v-le (list H 1 M eps-u)))))
    (if rtr24?
      (emit-raw! (vector-ref pgps 31) (fx+ nexp 1) 1 128 1
                 (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg))
                 (list (list 5 (u32s->u8v-le (list H nexp topk M)))))
      (emit-raw! rt-p (fxquotient (fx+ nexp 4) 4) gy-rt 32 4
                 (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg))
                 (list (list 5 (u32s->u8v-le (list H nexp topk M))))))
    (emit! 15 M 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw)) (list (list 3 (u32s->u8v-le (list H nexp topk M)))))
    (when (or holo-fast? holo?)
      ;; Prefer 4-warp parallel `kont_stile_holo_moe_coroute_fast_b` (`bx=128`, 4x+ faster); fallback to 1-warp!
      (emit-raw! (if holo-fast? (vector-ref pgps 41) (vector-ref pgps 22)) 1 1 (if holo-fast? 128 32) 1
                 (list (list 0 b-tids) (list 1 b-tw) (list 2 (vector-ref hbufs 0))
                       (list 3 (vector-ref hbufs 1)) (list 4 (vector-ref hbufs 2)) (list 5 (vector-ref hbufs 3)))
                 (list (list 6 (u32s->u8v-le (list M topk nexp lidx))))))
    (cond
      (sh-m8?
       (emit-raw! (vector-ref pgps 32) (fxquotient (+ sffn 15) 16) gy8 128 1
                  (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                  (list (list 4 (u32s->u8v-le (list sffn H M 0))))))
      (tc-sh?
       (emit-raw! (vector-ref pgps 18) (fxquotient (+ sffn 15) 16) gy24 128 1
                  (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                  (list (list 4 (u32s->u8v-le (list sffn H M 0))))))
      ((fx>= M 5)
       (emit-raw! (vector-ref pgps 14) (fxquotient sffn 2) gy16 32 4
                  (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                  (list (list 4 (u32s->u8v-le (list sffn H M 0))))))
      (else
       (emit! 5 (fxquotient sffn 4) gy4 32 4
              (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
              (list (list 4 (u32s->u8v-le (list sffn H M 0)))))))
    (let* ((tc-moe? (and (fx>= M 5) (fx<= M 32) (fx>= (vector-length pgps) 29)
                         (fx>= (vector-ref pgps 26) 0) (fx>= (vector-ref pgps 27) 0) (fx>= (vector-ref pgps 28) 0))))
      (cond
        (tc-moe?
         (emit-raw! (vector-ref pgps 26) 1 1 256 1
                    (list (list 0 b-tids) (list 1 b-ucnt) (list 2 b-ueid) (list 3 b-uscnt) (list 4 b-usl) (list 5 b-tw))
                    (list (list 6 (u32s->u8v-le (list nslots nexp 32 0)))))
         (emit-raw! (vector-ref pgps 27) (fxquotient mffn 4) nslots 128 1
                    (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8)
                          (list 3 b-ucnt) (list 4 b-ueid) (list 5 b-uscnt) (list 6 b-usl) (list 7 b-mact))
                    (list (list 8 (u32s->u8v-le (list mffn H topk 32 mgu-str))))))
        ((fx>= M 5)
         (emit-raw! (vector-ref pgps 4) 1 1 256 1
                    (list (list 0 b-tids) (list 1 b-ucnt) (list 2 b-ueid) (list 3 b-uscnt) (list 4 b-usl) (list 5 b-tw))
                    (list (list 6 (u32s->u8v-le (list nslots nexp 8 0)))))
         (emit-raw! (vector-ref pgps 5) (fxquotient mffn 4) nslots 32 4
                    (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8)
                          (list 3 b-ucnt) (list 4 b-ueid) (list 5 b-uscnt) (list 6 b-usl) (list 7 b-mact))
                    (list (list 8 (u32s->u8v-le (list mffn H topk nslots mgu-str))))))
        (else
         (emit! 16 (fxquotient mffn 4) nslots 32 4
                (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
                (list (list 5 (u32s->u8v-le (list mffn H topk M mgu-str)))))))
      (emit! 0 (fxquotient mffn 32) nslots 32 1 (list (list 0 b-mact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list nslots mffn)))))
      (cond
        ((and tc-moe? grp-q5k?)
         (emit-raw! (vector-ref pgps 28) (fxquotient (+ H 15) 16) nslots 128 1
                    (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-ucnt) (list 3 b-ueid)
                          (list 4 b-uscnt) (list 5 b-usl) (list 6 b-mout))
                    (list (list 7 (u32s->u8v-le (list H mffn topk 32 mdn-str)))))
         (emit-raw! (vector-ref pgps 7) (fxquotient (+ H 255) 256) M 256 1
                    (list (list 0 b-mout) (list 1 b-tw) (list 2 b-x))
                    (list (list 3 (u32s->u8v-le (list H topk M 0))))))
        ((and (fx>= M 5) grp-q5k?)
         (emit-raw! (vector-ref pgps 6) (fxquotient H 4) nslots 32 4
                    (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-ucnt) (list 3 b-ueid)
                          (list 4 b-uscnt) (list 5 b-usl) (list 6 b-mout))
                    (list (list 7 (u32s->u8v-le (list H mffn topk nslots mdn-str)))))
         (emit-raw! (vector-ref pgps 7) (fxquotient (+ H 255) 256) M 256 1
                    (list (list 0 b-mout) (list 1 b-tw) (list 2 b-x))
                    (list (list 3 (u32s->u8v-le (list H topk M 0))))))
        (else
         (emit! 17 (fxquotient H 4) M 32 4
                (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
                (list (list 5 (u32s->u8v-le (list H mffn topk M mdn-str))))))))
    (cond
      (tc-sh?
       (emit! 0 (fxquotient sffn 32) M 32 1 (list (list 0 b-sact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list M sffn)))))
       (emit-raw! (vector-ref pgps 19) (fxquotient (+ H 15) 16) gy32 128 1
                  (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-q8) (list 2 b-shg) (list 3 b-x))
                  (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
      ((fx>= M 5)
       (emit! 0 (fxquotient sffn 32) M 32 1 (list (list 0 b-sact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list M sffn)))))
       (emit-raw! (vector-ref pgps 15) (fxquotient H 4) gy16 32 4
                  (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-q8) (list 2 b-shg) (list 3 b-x))
                  (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
      (else
       (emit! 6 (fxquotient H 4) M 32 4
              (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-sact) (list 2 b-shg) (list 3 b-x))
              (list (list 4 (u32s->u8v-le (list H sffn M 0)))))))
    (void)))

;; Emit final RMSNorm + Pareto-Optimal LM-Head (`M >= 5`: single-pass INT8 TC
;; `Q6_K` fused 256-block argmax; `M <= 4`: Conformal `VCE-2` or dense `Q6_K`) +
;; Stage-2 Argmax + optional `kont_logit_entropy_b` live entropy/margin sensor!
(def (cuda-multisess-emit-lmhead! emit! emit-raw! eng sctx B (b-dum : :fixnum)
                                  (V : :fixnum) (H : :fixnum) (M : :fixnum) (eps-u : :integer)
                                  lm-tc-pso: (lm-tc-p : :fixnum := -1)
                                  lm-m8-pso: (lm-m8-p : :fixnum := -1)
                                  ent-pso: (ent-pso : :fixnum := -1)
                                  holo-bufs: (hbufs : :t := #f)) => :void
  (let* ((b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2))
         (b-log (vector-ref B 17)) (b-bv (vector-ref B 18)) (b-bi (vector-ref B 19))
         (b-otok (vector-ref B 20)) (b-oval (vector-ref B 21))
         (gy4 (fxquotient (fx+ M 3) 4)) (gy32 (fxquotient (fx+ M 31) 32))
         (vbp (cuda-whole-model-spec-ctx-vce-batch-psos sctx))
         (vbb (cuda-whole-model-spec-ctx-vce-batch-bufs sctx)))
    (emit! 3 M 1 256 1 (list (list 0 b-x) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8))
           (list (list 4 (u32s->u8v-le (list H 0 M eps-u)))))
    (cond
      ((and (fx>= M 2) (fx<= M 8) (fx>= lm-m8-p 0))
       (emit-raw! lm-m8-p 256 1 128 1
                  (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-bv) (list 3 b-bi))
                  (list (list 4 (u32s->u8v-le (list V H 256 M))))))
      ((and (fx>= M 5) (fx<= M 32) (fx>= lm-tc-p 0))
       (emit-raw! lm-tc-p 256 gy32 128 1
                  (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-bv) (list 3 b-bi))
                  (list (list 4 (u32s->u8v-le (list V H 256 M))))))
      ((and vbp vbb)
       (cuda-vce2-batch-emit-lmhead! emit-raw! vbp vbb (cuda-whole-model-engine-vce-bufs eng)
                                     (cuda-whole-model-engine-out-w-buf eng) b-q8 b-log b-bv b-bi b-otok
                                     V H M gy4 (cuda-whole-model-spec-ctx-vce-max-surv sctx)
                                     (cuda-whole-model-spec-ctx-vce-tau-mnats sctx)))
      (else
       (emit! 1 (fxquotient (+ V 3) 4) gy4 32 4
              (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum))
              (list (list 4 (u32s->u8v-le (list V H M 0)))))
       (emit! 12 256 M 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 M 0)))))))
    (emit! 13 1 M 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 M 0)))))
    (when (and hbufs (fx>= ent-pso 0))
      (emit-raw! ent-pso M 1 256 1
                 (list (list 0 b-bv) (list 1 (vector-ref hbufs 5)) (list 2 (vector-ref hbufs 6)) (list 3 (vector-ref hbufs 7)))
                 (list (list 4 (u32s->u8v-le (list 256 64 0 0))))))
    (void)))
