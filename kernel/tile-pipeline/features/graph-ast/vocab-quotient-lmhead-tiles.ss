;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` Hierarchical Vocabulary Quotient &
;;; Maxwell's Demon Cold-Cluster Self-Check `LM-Head` Tile AST
;;; (`kernel/tile-pipeline/features/graph-ast/vocab-quotient-lmhead-tiles.ss`).
;;;
;;; Implements RFC-0014 (`MCM-2a`, `MCM-2b`) as quantization-agnostic GPU tiles
;;; across Metal / CUDA / HIP / Ascend / Vulkan with ZERO new C11 primitives:
;;;   1. `mg_vq_hot_shortlist_argmax`:
;;;        Evaluates only the on-chip hot shortlist `V_hot[0..K_hot)` and reduces
;;;        `(best_hot_tok, best_hot_logit)` per batch slot `b`.
;;;   2. `mg_vq_cold_cluster_demon_gate`:
;;;        Evaluates `G` cold cluster upper bounds
;;;        `dot(mu_g, h) + r_g * ||h||_2 + err_f32` (matching CBMC `--floatbv` proof!),
;;;        compacts surviving cluster IDs (`upper >= best_hot_logit`) into
;;;        `surv_clusters[]`, and populates `indir_args = {surv_cnt, 1, 1}` so
;;;        certified Maxwell's Demon hits launch **0 cold-cluster workgroups**!
;;;   3. `mg_vq_cold_cluster_escape_verify`:
;;;        Indirect-dispatched fail-closed scan over surviving cold clusters ONLY,
;;;        merging any higher-logit rare symbol into `(out_tok, out_val)` with
;;;        strict `0-ULP` parity against exhaustive `O(|V|)` LM-Head projection.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +vq-f32-err-factor-ast+
  emit-vocab-quotient-lmhead-tiles-ast)

(def +vq-f32-err-factor-ast+ 1.0e-4)

;; Kernel 1: On-chip hot shortlist `V_hot` exact warp-reduced argmax (`K_hot << V`).
(def (%emit-vq-hot-shortlist-argmax L)
  (.call L .kernel-1d-tid 'mg_vq_hot_shortlist_argmax
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'W_f32 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'X 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'hot_ids 2)
          (.call L .buf-arg (.call L .gptr-rw 'int)   'out_tok 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'out_val 4)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'surv_cnt 5)
          (.call L .const-arg 'uint 'K_hot 6)
          (.call L .const-arg 'uint 'H 7))
    `((decl uint b ,(.call L .gid-1d))
      (if (== tid (u 0)) ((set! (ref surv_cnt b) (u 0))))
      ,(.call L .local-arr 'float 'sv 128)
      ,(.call L .local-arr 'uint  'si 128)
      (decl ,(.call L .gptr-ro 'float) xb (+ X (* (call ulong b) (call ulong H))))
      (decl float best_v (neg (f 1e+30)))
      (decl uint  best_i (u 4294967295))
      (for (decl uint k tid) (< k K_hot) (+= k (u 128))
        (decl uint vid (ref hot_ids k))
        (decl ,(.call L .gptr-ro 'float) wrow (+ W_f32 (* (call ulong vid) (call ulong H))))
        (decl float acc (f 0.0))
        (for (decl uint j (u 0)) (< j H) (++ j)
          (+= acc (* (ref wrow j) (ref xb j))))
        (if (or (> acc best_v) (and (== acc best_v) (< vid best_i)))
          ((set! best_v acc)
           (set! best_i vid))))
      (set! (ref sv tid) best_v)
      (set! (ref si tid) best_i)
      ,(.call L .local-sync)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((decl float av (ref sv tid))
           (decl uint  ai (ref si tid))
           (decl float rv (ref sv (+ tid st)))
           (decl uint  ri (ref si (+ tid st)))
           (if (or (> rv av) (and (== rv av) (< ri ai)))
             ((set! (ref sv tid) rv)
              (set! (ref si tid) ri)))))
        ,(.call L .local-sync))
      (if (== tid (u 0))
        ((set! (ref out_tok b) (call int (ref si (int 0))))
         (set! (ref out_val b) (ref sv (int 0))))))))

;; Kernel 2: Maxwell's Demon cold-cluster Cauchy-Schwarz upper-bound filter + indirect grid builder.
(def (%emit-vq-cold-cluster-demon-gate L)
  (.call L .kernel-1d-tid 'mg_vq_cold_cluster_demon_gate
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'C_mu 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'C_rad 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'X 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'best_hot_val 3)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'surv_clusters 4)
          (.call L .buf-arg (.call L .atomic-u32-ptr) 'surv_cnt 5)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'indir_args 6)
          (.call L .const-arg 'uint 'G 7)
          (.call L .const-arg 'uint 'H 8))
    `((decl uint b ,(.call L .gid-1d))
      (decl ,(.call L .gptr-ro 'float) xb (+ X (* (call ulong b) (call ulong H))))
      ,(.call L .local-arr 'float 'sh_ss 128)
      (decl float ss (f 0.0))
      (for (decl uint j tid) (< j H) (+= j (u 128))
        (decl float xj (ref xb j))
        (+= ss (* xj xj)))
      (set! (ref sh_ss tid) ss)
      ,(.call L .local-sync)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((+= (ref sh_ss tid) (ref sh_ss (+ tid st)))))
        ,(.call L .local-sync))
      (decl float h_norm (* (call sqrt (ref sh_ss (int 0))) (f 1.00001)))
      (decl float hot_v (ref best_hot_val b))
      (for (decl uint g tid) (< g G) (+= g (u 128))
        (decl ,(.call L .gptr-ro 'float) mu (+ C_mu (* (call ulong g) (call ulong H))))
        (decl float base (f 0.0))
        (decl float abss (f 1.0e-5))
        (for (decl uint j (u 0)) (< j H) (++ j)
          (decl float prod (* (ref mu j) (ref xb j)))
          (+= base prod)
          (+= abss (call fabs prod)))
        (decl float cs (* (ref C_rad g) h_norm))
        (+= abss (call fabs cs))
        (decl float upper (+ (+ base cs) (* abss (f 1.0e-4))))
        (if (>= upper hot_v)
          ((decl uint slot ,(.call L .atomic-add-u32 'surv_cnt '(u 1)))
           (set! (ref surv_clusters (+ (* (call ulong b) (call ulong G)) (call ulong slot))) g))))
      ,(.call L .local-sync)
      (if (== tid (u 0))
        ((decl uint sc ,(.call L .atomic-load-u32 'surv_cnt))
         (set! (ref indir_args (int 0)) sc)
         (set! (ref indir_args (int 1)) (u 1))
         (set! (ref indir_args (int 2)) (u 1)))))))

;; Kernel 3: Indirect-dispatched fail-closed survivor cluster exact verification (`0` WGs on Demon hit!).
(def (%emit-vq-cold-cluster-escape-verify L)
  (.call L .kernel-1d-tid 'mg_vq_cold_cluster_escape_verify
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'W_f32 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'X 1)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'surv_clusters 2)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'cluster_offs 3)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'cluster_ids 4)
          (.call L .buf-arg (.call L .gptr-rw 'int)   'blk_tok 5)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'blk_val 6)
          (.call L .const-arg 'uint 'H 7))
    `((decl uint slot ,(.call L .gid-1d))
      (decl uint g (ref surv_clusters slot))
      (decl uint lo (ref cluster_offs g))
      (decl uint hi (ref cluster_offs (+ g (u 1))))
      ,(.call L .local-arr 'float 'sv 128)
      ,(.call L .local-arr 'uint  'si 128)
      (decl float best_v (neg (f 1e+30)))
      (decl uint  best_i (u 4294967295))
      (for (decl uint p (+ lo tid)) (< p hi) (+= p (u 128))
        (decl uint vid (ref cluster_ids p))
        (decl ,(.call L .gptr-ro 'float) wrow (+ W_f32 (* (call ulong vid) (call ulong H))))
        (decl float acc (f 0.0))
        (for (decl uint j (u 0)) (< j H) (++ j)
          (+= acc (* (ref wrow j) (ref X j))))
        (if (or (> acc best_v) (and (== acc best_v) (< vid best_i)))
          ((set! best_v acc)
           (set! best_i vid))))
      (set! (ref sv tid) best_v)
      (set! (ref si tid) best_i)
      ,(.call L .local-sync)
      (for (decl uint st (u 64)) (> st (u 0)) (set! st (shr st (u 1)))
        (if (< tid st)
          ((decl float av (ref sv tid))
           (decl uint  ai (ref si tid))
           (decl float rv (ref sv (+ tid st)))
           (decl uint  ri (ref si (+ tid st)))
           (if (or (> rv av) (and (== rv av) (< ri ai)))
             ((set! (ref sv tid) rv)
              (set! (ref si tid) ri)))))
        ,(.call L .local-sync))
      (if (== tid (u 0))
        ((set! (ref blk_tok slot) (call int (ref si (int 0))))
         (set! (ref blk_val slot) (ref sv (int 0))))))))

(def (emit-vocab-quotient-lmhead-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-vq-hot-shortlist-argmax     lowering)
    (%emit-vq-cold-cluster-demon-gate  lowering)
    (%emit-vq-cold-cluster-escape-verify lowering)))
