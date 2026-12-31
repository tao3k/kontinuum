;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Split-Indirect MoE table structs, PSO resolution, and Tier-2 ring binding.

(import (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-barrier-256b!
                 tape-record-set-concurrent! +gpu-disp-barrier+
                 u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-node-reads dag-node-writes dag-node-hard-fence?
                 dag-extract-conservative-node
                 dag-compile-concurrent-blocks-with-marks!
                 dag-concurrent-profitable?
                 dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-b1-effective-floor-q16 bounded-kl-effective-k-min
                 single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state? pre-wired-pool-lookup-slot)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 live-single-cb-mode-a-cert-admissible?
                 live-recurrent-split-single-cb-admissible?
                 live-recurrent-split-single-cb-batch-admissible?
                 split-ind-row-floor-q16
                 live-recurrent-split-checkpointed-mode-b-admissible?
                 overram-linear-checkpointed-mode-b-admissible?
                 live-recurrent-split-recovery-bounds
                 ics-bkl-mode-b-max-layer-misses
                 split-ind-bailout-cooldown split-ind-rate-gated-bailout?
                 split-ind-next-consec-clean split-ind-wave-end-cooldown
                 split-ind-oopp-sb-cache-admissible?
                 split-ind-batch-cold-compile-observed?
                 split-ind-root-row
                 SlabConvergencePolicy.)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-superblock-layers wave-gov-single-cb-max-layer-misses)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss")

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

(def +split-ind-max-batch+ 64)
(def +split-ind-max-indir-disps+ 2048)

(defstruct expert-slab-split-ind-table
  ((n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (cap-per-layer : :fixnum)
   (has-recurrent? : :boolean) (gated-rec-ready? : :boolean) (gated-batch-rec-ready? : :boolean)
   (b-res : :fixnum) (res-bytes : :fixnum) (max-ind-b : :fixnum) (save-res-buf : :fixnum)
   (moe-entry-ops : :s32vector) (layer-end-ops : :s32vector)
   (pso-gu-ind-v : :s32vector) (pso-dn-ind-v : :s32vector)
   (pso-conv-orig : :fixnum) (pso-conv-gated : :fixnum)
   (pso-conv-l2-orig : :fixnum) (pso-conv-l2-gated : :fixnum)
   (pso-gdn-orig : :fixnum)  (pso-gdn-gated : :fixnum) (pso-gdn-fb : :fixnum) (pso-gdn-fb-gated : :fixnum)
   (pso-gdn-narrow : :fixnum) (pso-gdn-narrow-gated : :fixnum) (pso-gdn-tree-narrow : :fixnum) (pso-gdn-c16 : :fixnum) (pso-gdn-c16-gated : :fixnum)
   (pso-ple-orig : :fixnum)  (pso-ple-gated : :fixnum)
   (e2addr-g-bufs : :s32vector) (e2addr-u-bufs : :s32vector)
   (e2addr-d-bufs : :s32vector) (eff-w-bufs : :s32vector)
   (slot-eids-by-layer : :vector) (miss-flag-buf : :fixnum)
   (miss-u32 : :u32vector) (zero-u32 : :u32vector)
   (tape-u8 : :u8vector) (tape-cap : :fixnum)
   (sb-cache : :t) (sb-cache-enc : :t) (sb-cache-rev : :fixnum)
   (fast-1cb-hits : :fixnum) (batch-1cb-hits : :fixnum) (batch-sb-compiles : :fixnum) (superblock-hits : :fixnum) (superblock-misses : :fixnum)
   (in-place-recoveries : :fixnum) (consec-clean : :fixnum)
   (roi-score : :fixnum) (cooldown-left : :fixnum) (last-miss-layer : :fixnum)
   ;; Unified Tier-1 ∪ Tier-2 pre-wired ring direct GPU addressing
   (t2-ready? : :boolean) (t2-sc : :fixnum)
   (t2-base-g : :integer) (t2-base-u : :integer) (t2-base-d : :integer)
   (t2-gs : :integer) (t2-us : :integer) (t2-ds : :integer)
   (t2-slot-layer : :s32vector) (t2-slot-eid : :s32vector)
   (t2-binds : :fixnum) (t2-evicts : :fixnum) (t2-tmp2 : :u32vector)
   ;; 1-CB AMX Grouped-GEMM for `9 <= B <= 64`
   (gg-1cb-ready? : :boolean) (pso-coal-1cb : :fixnum) (pso-redk-renorm : :fixnum)
   (pso-gu-gg-v : :s32vector) (gu-gg-tg-v : :s32vector) (pso-dn-gg-v : :s32vector)
   (gg-bk-valid-buf : :fixnum) (gg-wsrc-t1-buf : :fixnum)
   ;; Read-only entropy stratum counters for live silicon telemetry
   (ultra-calm-waves : :fixnum) (calm-waves : :fixnum) (active-waves : :fixnum)
   ;; Hardware-Indirect Zero-Waste Single-Encoder Superblock
   (ind-gate-ready? : :boolean) (pso-args-init : :fixnum) (pso-args-gate : :fixnum)
   (args-src-buf : :fixnum) (args-live-buf : :fixnum) (ind-gate-waves : :fixnum)
   ;; Concurrent DAG Superblock + Fused 1-TG Plan + Compact 4-Warp MoE + Multi-Row Coalesced (`B in 2..4`)
   (compact-plan-ready? : :boolean) (pso-plan : :fixnum)
   (pso-gu-cmp-v : :s32vector) (pso-dn-cmp-v : :s32vector)
   (mrow-ready? : :boolean) (pso-gu-mrow-v : :s32vector) (pso-dn-mrow-v : :s32vector)
   (kept-bk-buf : :fixnum) (row-kept-buf : :fixnum)
   (compact-plan-waves : :fixnum) (conc-dag-tapes : :fixnum) (conc-dag-bars-saved : :fixnum)
   (in-place-plan-resumes : :fixnum)
   (surge-cap-extra : :fixnum)
   (q2-surge-cap-extra : :fixnum)
   (closed? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-split-ind-table)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%ensure-tape! (tbl : expert-slab-split-ind-table) (need : :fixnum)) => :u8vector
  (if (fx<= need (expert-slab-split-ind-table-tape-cap tbl))
    (expert-slab-split-ind-table-tape-u8 tbl)
    (let* ((nc (let lp ((c (fxmax 1024 (expert-slab-split-ind-table-tape-cap tbl))))
                 (if (fx>= c need) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (expert-slab-split-ind-table-tape-u8 tbl) nt)
      (set! (expert-slab-split-ind-table-tape-cap tbl) nc)
      nt)))

(def (%op-writes-buf? (meta : :u32vector) (buf : :fixnum)) => :boolean
  (let ((k (u32vector-ref meta 0)))
    (cond
      ((or (fx= k +mg-op-hc-post-inject+) (fx= k +mg-op-residual-add+))
       (fx= (u32vector-ref meta 1) buf))
      ((fx= k +mg-op-rmsnorm-add+)
       (fx= (u32vector-ref meta 2) buf))
      ((fx= k +mg-op-merge-norm-scale+)
       (fx= (u32vector-ref meta 3) buf))
      (else #f))))

;; Model-blind discovery of primary residual stream (`b-h4` on HC, `b-x` on standard),
;; per-layer post-Attn/GDN entry `moe-entry-ops[l]`, and post-MoE `layer-end-ops[l]`.
(def (%discover-layout prog (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure))
  (let* ((nl   (vector-length lays))
         (nops (gpu-prog-op-count prog))
         (meta (make-u32vector 40 0)))
    (if (or (fx<= nl 0) (fx<= nops 1))
      (values #f -1 0 (make-s32vector 0) (make-s32vector 0))
      (begin
        (gpu-prog-read-op prog 0 meta)
        (if (not (fx= (u32vector-ref meta 0) +mg-op-embed+))
          (values #f -1 0 (make-s32vector 0) (make-s32vector 0))
          (let* ((b-res     (:- (u32vector-ref meta 1) :fixnum))
                 (res-H     (:- (u32vector-ref meta 25) :fixnum))
                 (res-ns    (fxmax 1 (:- (u32vector-ref meta 26) :fixnum)))
                 (res-bytes (fx* res-H (fx* res-ns 4)))
                 (entries   (make-s32vector nl -1))
                 (ends      (make-s32vector nl -1))
                 (ok?       (and (fx>= b-res 0) (fx> res-bytes 0))))
            (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
              (let* ((rop      (:- (lay-router-fn (vector-ref lays l)) :fixnum))
                     (mlo      (:- (lay-merge-fn (vector-ref lays l)) :fixnum))
                     (prev-end (if (fx= l 0) 1 (s32vector-ref ends (fx- l 1))))
                     (lim      (if (fx< (fx+ l 1) nl)
                                 (:- (lay-router-fn (vector-ref lays (fx+ l 1))) :fixnum)
                                 nops))
                     (me       (let back ((op (fx- rop 1)))
                                 (if (fx< op prev-end)
                                   -1
                                   (begin
                                     (gpu-prog-read-op prog op meta)
                                     (if (%op-writes-buf? meta b-res) (fx+ op 1) (back (fx- op 1)))))))
                     (le       (let fwd ((op mlo))
                                 (if (fx>= op lim)
                                   -1
                                   (begin
                                     (gpu-prog-read-op prog op meta)
                                     (if (%op-writes-buf? meta b-res) (fx+ op 1) (fwd (fx+ op 1))))))))
                (if (live-recurrent-split-recovery-bounds prev-end me rop le nops)
                  (begin (s32vector-set! entries l me) (s32vector-set! ends l le))
                  (set! ok? #f))))
            (values ok? b-res res-bytes entries ends)))))))

(def (%resolve-split-ind-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((gv (make-s32vector nl -1)) (dv (make-s32vector nl -1)) (ok? #t))
    (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
      (let* ((ly (vector-ref lays l))
             (gt (:- (gu-type-fn ly) :fixnum))
             (dt (:- (dn-type-fn ly) :fixnum))
             (gn (case gt
                   ((2) "mg_moe_gu_split_ind_q4_0") ((8) "mg_moe_gu_split_ind_q8_0")
                   ((12) "mg_moe_gu_split_ind_q4_k") ((13) "mg_moe_gu_split_ind_q5_k")
                   ((23) "mg_moe_gu_split_ind_iq4xs") (else #f)))
             (dn (case dt
                   ((2) "mg_moe_down_ind_q4_0") ((6) "mg_moe_down_ind_q5_0")
                   ((8) "mg_moe_down_ind_q8_0") ((12) "mg_moe_down_ind_q4_k")
                   ((13) "mg_moe_down_ind_q5_k") ((14) "mg_moe_down_ind_q6_k")
                   ((23) "mg_moe_down_ind_iq4xs") (else #f)))
             (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
             (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
        (if (and (fx>= pg 0) (fx>= pd 0))
          (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd))
          (set! ok? #f))))
    (values ok? gv dv)))

(def (%resolve-split-ind-compact-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((pp (gpu-prog-resolve-pso! prog 1 "mg_moe_split_ind_plan" -1 0 0 0 0))
        (gv (make-s32vector nl -1))
        (dv (make-s32vector nl -1)))
    (if (fx< pp 0)
      (values #f -1 gv dv)
      (let ((ok? #t))
        (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
          (let* ((ly (vector-ref lays l))
                 (gt (:- (gu-type-fn ly) :fixnum))
                 (dt (:- (dn-type-fn ly) :fixnum))
                 (gn (case gt
                       ((2) "mg_moe_gu_split_ind_compact_q4_0") ((8) "mg_moe_gu_split_ind_compact_q8_0")
                       ((12) "mg_moe_gu_split_ind_compact_q4_k") ((13) "mg_moe_gu_split_ind_compact_q5_k")
                       ((23) "mg_moe_gu_split_ind_compact_iq4xs") (else #f)))
                 (dn (case dt
                       ((2) "mg_moe_down_ind_compact_q4_0") ((6) "mg_moe_down_ind_compact_q5_0")
                       ((8) "mg_moe_down_ind_compact_q8_0") ((12) "mg_moe_down_ind_compact_q4_k")
                       ((13) "mg_moe_down_ind_compact_q5_k") ((14) "mg_moe_down_ind_compact_q6_k")
                       ((23) "mg_moe_down_ind_compact_iq4xs") (else #f)))
                 (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
                 (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
            (if (and (fx>= pg 0) (fx>= pd 0))
              (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd))
              (set! ok? #f))))
        (values ok? pp gv dv)))))

(def (%resolve-split-ind-mrow-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((gv (make-s32vector nl -1))
        (dv (make-s32vector nl -1))
        (any-ok? #f))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let* ((ly (vector-ref lays l))
             (gt (:- (gu-type-fn ly) :fixnum))
             (dt (:- (dn-type-fn ly) :fixnum))
             (gn (if (fx= gt 12) "mg_moe_gu_split_ind_compact_mrow_q4_k" #f))
             (dn (cond ((fx= dt 12) "mg_moe_down_ind_compact_mrow_q4_k")
                       ((fx= dt 14) "mg_moe_down_ind_compact_mrow_q6_k")
                       (else #f)))
             (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
             (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
        (when (and (fx>= pg 0) (fx>= pd 0))
          (s32vector-set! gv l pg)
          (s32vector-set! dv l pd)
          (set! any-ok? #t))))
    (values any-ok? gv dv)))

(def (%resolve-split-gg-1cb-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((pc  (gpu-prog-resolve-pso! prog 1 "mg_moe_coalesce_res_1cb" -1 0 0 0 0))
        (pr  (gpu-prog-resolve-pso! prog 1 "mg_moe_reduce_k_renorm_f32" -1 0 0 0 0))
        (gv  (make-s32vector nl -1))
        (gtv (make-s32vector nl 128))
        (dv  (make-s32vector nl -1)))
    (if (or (fx< pc 0) (fx< pr 0))
      (values #f -1 -1 gv gtv dv)
      (let ((ok? #t))
        (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
          (let* ((ly (vector-ref lays l))
                 (gt (:- (gu-type-fn ly) :fixnum))
                 (dt (:- (dn-type-fn ly) :fixnum))
                 (gn (case gt
                       ((2) "mg_moe_gu_split_camx_wave_q4_0") ((8) "mg_moe_gu_split_camx_wave_q8_0")
                       ((12) "mg_moe_gu_split_camx_wave_q4_k") ((13) "mg_moe_gu_split_camx_wave_q5_k")
                       ((23) "mg_moe_gu_split_camx_wave_iq4xs") (else #f)))
                 (dn (case dt
                       ((2) "mg_moe_dn_camx_wave_q4_0") ((6) "mg_moe_dn_camx_wave_q5_0")
                       ((8) "mg_moe_dn_camx_wave_q8_0") ((12) "mg_moe_dn_camx_wave_q4_k")
                       ((13) "mg_moe_dn_camx_wave_q5_k") ((14) "mg_moe_dn_camx_wave_q6_k")
                       ((23) "mg_moe_dn_camx_wave_iq4xs")
                       (else #f)))
                 (pg (if gn (gpu-prog-resolve-pso! prog 1 gn -1 0 0 0 0) -1))
                 (pd (if dn (gpu-prog-resolve-pso! prog 1 dn -1 0 0 0 0) -1)))
            (if (and (fx>= pg 0) (fx>= pd 0))
              (begin
                (s32vector-set! gv l pg)
                (s32vector-set! gtv l (if (or (fx= gt 12) (fx= gt 2) (fx= gt 8)) 256 128))
                (s32vector-set! dv l pd))
              (set! ok? #f))))
        (values ok? pc pr gv gtv dv)))))

(def (expert-slab-split-ind-create!
       prog (nl : :fixnum) (E : :fixnum) (K : :fixnum) (cap : :fixnum)
       (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure)
       (lay-gu-type-fn : :procedure) (lay-dn-type-fn : :procedure))
  (let-values (((pso-ok? p-gu-v p-dn-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0))
                  (%resolve-split-ind-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f (make-s32vector 0) (make-s32vector 0))))
               ((gg-pso-ok? p-coal1 p-redr p-gug-v p-gug-tg-v p-dng-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0))
                  (%resolve-split-gg-1cb-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f -1 -1 (make-s32vector 0) (make-s32vector 0) (make-s32vector 0))))
               ((lay-ok? b-res res-bytes entries ends)
                (%discover-layout prog lays lay-router-fn lay-merge-fn)))
    (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
           (has-ple? (and (gpu-prog-has-ple? prog) #t))
           (p-co     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0) -1))
           (p-cg     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b_gated" -1 0 0 0 0) -1))
           (p-cl2o   (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_l2norm_b" -1 0 0 0 0) -1))
           (p-cl2g   (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_l2norm_b_gated" -1 0 0 0 0) -1))
           (p-go     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1" -1 0 0 0 0) -1))
           (p-gg     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1_gated" -1 0 0 0 0) -1))
           (p-gfb    (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0) -1))
           (p-gfbg   (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b_gated" -1 0 0 0 0) -1))
           (p-gn     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_narrow_b" -1 0 0 0 0) -1))
           (p-gng    (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_narrow_b_gated" -1 0 0 0 0) -1))
           (p-gt     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_tree_narrow_b" -1 0 0 0 0) -1))
           (p-gc16   (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_c16_b" -1 0 0 0 0) -1))
           (p-gc16g  (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_c16_b_gated" -1 0 0 0 0) -1))
           (p-po     (if has-ple? (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0) -1))
           (p-pg     (if has-ple? (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b_gated" -1 0 0 0 0) -1))
           (rec-ok?  (or (not has-rec?)
                         (and (fx>= p-co 0) (fx>= p-cg 0) (fx>= p-go 0) (fx>= p-gg 0)
                              (or (not has-ple?) (and (fx>= p-po 0) (fx>= p-pg 0))))))
           (brec-ok? (and rec-ok? (or (not has-rec?) (and (fx>= p-gng 0) (fx>= p-gfbg 0) (fx>= p-gc16g 0))))))
      (if (not (and pso-ok? lay-ok? rec-ok?))
        #f
        (let* ((gbufs (make-s32vector nl -1))
               (ubufs (make-s32vector nl -1))
               (dbufs (make-s32vector nl -1))
               (wbufs (make-s32vector nl -1))
               (seids (make-vector nl #f))
               (mflag (gpu-prog-alloc-raw-buf! prog 4 0))
               (sres64 (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* +split-ind-max-batch+ res-bytes)) 0))
               (sres8  (if (fx>= sres64 0) sres64 (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* 8 res-bytes)) 0)))
               (max-b  (cond ((fx>= sres64 0) +split-ind-max-batch+)
                             ((fx>= sres8 0) 8)
                             (else 1)))
               (sres   (if (fx>= sres8 0) sres8 (gpu-prog-alloc-raw-buf! prog (fx* nl res-bytes) 0)))
               (z64   (make-u8vector (fx* E 8) 0))
               (ok?   (and (fx>= mflag 0) (fx>= sres 0))))
          (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
            (let ((gb (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                  (ub (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                  (db (gpu-prog-alloc-raw-buf! prog (fx* E 8) 0))
                  (wb (gpu-prog-alloc-raw-buf! prog (fx* 2048 (fx* (fxmax 8 K) 4)) 0)))
              (if (and (fx>= gb 0) (fx>= ub 0) (fx>= db 0) (fx>= wb 0))
                (begin
                  (gpu-prog-write-u8! prog gb 0 z64 (fx* E 8))
                  (gpu-prog-write-u8! prog ub 0 z64 (fx* E 8))
                  (gpu-prog-write-u8! prog db 0 z64 (fx* E 8))
                  (s32vector-set! gbufs l gb) (s32vector-set! ubufs l ub)
                  (s32vector-set! dbufs l db) (s32vector-set! wbufs l wb)
                  (vector-set! seids l (make-s32vector (fxmax cap E) -1)))
                (begin
                  (when (fx>= gb 0) (gpu-prog-free-buf! prog gb))
                  (when (fx>= ub 0) (gpu-prog-free-buf! prog ub))
                  (when (fx>= db 0) (gpu-prog-free-buf! prog db))
                  (when (fx>= wb 0) (gpu-prog-free-buf! prog wb))
                  (set! ok? #f)))))
          (if (not ok?)
            (begin
              (when (fx>= mflag 0) (gpu-prog-free-buf! prog mflag))
              (when (fx>= sres 0) (gpu-prog-free-buf! prog sres))
              (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)))
                (when (fx>= (s32vector-ref ubufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref ubufs l)))
                (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)))
                (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l))))
              #f)
            (let-values (((cmp-pso-ok? p-plan p-guc-v p-dnc-v)
                          (%resolve-split-ind-compact-psos prog nl lays lay-gu-type-fn lay-dn-type-fn))
                         ((mrow-pso-ok? p-gum-v p-dnm-v)
                          (%resolve-split-ind-mrow-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)))
              (let* ((gg-bkv (if gg-pso-ok? (gpu-prog-alloc-raw-buf! prog (fx* +split-ind-max-batch+ (fx* (fxmax 8 K) 4)) 0) -1))
                     (gg-ws  (if (and gg-pso-ok? (fx>= gg-bkv 0)) (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 512 E) 4) 0) -1))
                     (gg-ok? (and gg-pso-ok? (fx>= gg-bkv 0) (fx>= gg-ws 0)))
                     (p-ai   (gpu-prog-resolve-pso! prog 1 "mg_split_ind_args_init" -1 0 0 0 0))
                     (p-ag   (gpu-prog-resolve-pso! prog 1 "mg_split_ind_args_gate" -1 0 0 0 0))
                     (asrc   (if (and (fx>= p-ai 0) (fx>= p-ag 0))
                               (gpu-prog-alloc-raw-buf! prog (fx* +split-ind-max-indir-disps+ 12) 0) -1))
                     (alive  (if (fx>= asrc 0)
                               (gpu-prog-alloc-raw-buf! prog (fx* +split-ind-max-indir-disps+ 12) 0) -1))
                     (ig-ok? (and (fx>= p-ai 0) (fx>= p-ag 0) (fx>= asrc 0) (fx>= alive 0)))
                     (kbk    (if (and ig-ok? cmp-pso-ok?)
                               (gpu-prog-alloc-raw-buf! prog (fx* +split-ind-max-batch+ (fx* (fxmax 8 K) 4)) 0) -1))
                     (rkr    (if (fx>= kbk 0)
                               (gpu-prog-alloc-raw-buf! prog (fx* +split-ind-max-batch+ 8) 0) -1))
                     (cmp-ok? (and ig-ok? cmp-pso-ok? (fx>= kbk 0) (fx>= rkr 0))))
                (if gg-ok?
                  (let ((wv (make-u32vector (fxmax 512 E) #xFFFFFFFE)))
                    (gpu-prog-write-u32! prog gg-ws 0 wv (fxmax 512 E)))
                  (begin
                    (when (fx>= gg-bkv 0) (gpu-prog-free-buf! prog gg-bkv) (set! gg-bkv -1))
                    (when (fx>= gg-ws 0)  (gpu-prog-free-buf! prog gg-ws)  (set! gg-ws -1))))
                (unless ig-ok?
                  (when (fx>= asrc 0)  (gpu-prog-free-buf! prog asrc)  (set! asrc -1))
                  (when (fx>= alive 0) (gpu-prog-free-buf! prog alive) (set! alive -1)))
                (unless cmp-ok?
                  (when (fx>= kbk 0) (gpu-prog-free-buf! prog kbk) (set! kbk -1))
                  (when (fx>= rkr 0) (gpu-prog-free-buf! prog rkr) (set! rkr -1)))
                (make-expert-slab-split-ind-table
                  nl E K cap has-rec? rec-ok? brec-ok? b-res res-bytes max-b sres entries ends
                  p-gu-v p-dn-v p-co p-cg p-cl2o p-cl2g p-go p-gg p-gfb p-gfbg p-gn p-gng p-gt p-gc16 p-gc16g p-po p-pg
                  gbufs ubufs dbufs wbufs seids mflag
                  (make-u32vector 1 0) (make-u32vector 1 0)
                  (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
                  (make-hash-table) #f -1 0 0 0 0 0 0 0 8 0 -1
                  #f 0 0 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0)
                  gg-ok? p-coal1 p-redr p-gug-v p-gug-tg-v p-dng-v gg-bkv gg-ws
                  0 0 0
                  ig-ok? p-ai p-ag asrc alive 0
                  cmp-ok? p-plan p-guc-v p-dnc-v (and cmp-ok? mrow-pso-ok?) p-gum-v p-dnm-v kbk rkr 0 0 0 0
                  0 0 #f)))))))))

(def (%read-dev-buf-gpu-addr64 prog (scratch-e2 : :fixnum) (dev-bid : :fixnum) (tmp2 : :u32vector)) => :integer
  (if (or (fx< scratch-e2 0) (fx< dev-bid 0))
    0
    (let ((rc (gpu-prog-write-handle-gpu-addr! prog scratch-e2 0 (%h-dev dev-bid))))
      (if (not (and (fixnum? rc) (fx= rc 0)))
        0
        (begin
          (gpu-prog-read-u32! prog scratch-e2 0 tmp2 2)
          (gpu-prog-write-handle-gpu-addr! prog scratch-e2 0 +dev-buf-dummy+)
          (+ (u32vector-ref tmp2 0) (* (u32vector-ref tmp2 1) 4294967296)))))))

(def (%write-u64-e2addr! prog (e2-bid : :fixnum) (eid : :fixnum) (addr64 : :integer) (tmp2 : :u32vector)) => :void
  (u32vector-set! tmp2 0 (:- (bitwise-and addr64 #xFFFFFFFF) :fixnum))
  (u32vector-set! tmp2 1 (:- (bitwise-and (arithmetic-shift addr64 -32) #xFFFFFFFF) :fixnum))
  (gpu-prog-write-u32! prog e2-bid (fx* eid 8) tmp2 2)
  (void))

;; Attach pre-wired Tier-2 staging ring buffers (`sgu`, `sup`, `sdn`)
;; for direct GPU-addressable 1-CB execution (`0` extra wired RAM, Metal residency-set pinned).
(def (expert-slab-split-ind-attach-t2-ring!
       tbl prog (sc : :fixnum)
       (sgu-bid : :fixnum) (sup-bid : :fixnum) (sdn-bid : :fixnum)
       (gs : :integer) (us : :integer) (ds : :integer)) => :boolean
  (if (or (not (expert-slab-split-ind-table? tbl))
          (expert-slab-split-ind-table-closed? (:- tbl expert-slab-split-ind-table))
          (fx<= sc 0) (<= gs 0) (<= us 0) (<= ds 0))
    #f
    (let* ((t    (:- tbl expert-slab-split-ind-table))
           (e2g0 (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) 0))
           (tmp2 (expert-slab-split-ind-table-t2-tmp2 t))
           (bg   (%read-dev-buf-gpu-addr64 prog e2g0 sgu-bid tmp2))
           (bu   (%read-dev-buf-gpu-addr64 prog e2g0 sup-bid tmp2))
           (bd   (%read-dev-buf-gpu-addr64 prog e2g0 sdn-bid tmp2)))
      (if (and (> bg 0) (> bu 0) (> bd 0))
        (begin
          (set! (expert-slab-split-ind-table-t2-ready? t) #t)
          (set! (expert-slab-split-ind-table-t2-sc t) sc)
          (set! (expert-slab-split-ind-table-t2-base-g t) bg)
          (set! (expert-slab-split-ind-table-t2-base-u t) bu)
          (set! (expert-slab-split-ind-table-t2-base-d t) bd)
          (set! (expert-slab-split-ind-table-t2-gs t) gs)
          (set! (expert-slab-split-ind-table-t2-us t) us)
          (set! (expert-slab-split-ind-table-t2-ds t) ds)
          (set! (expert-slab-split-ind-table-t2-slot-layer t) (make-s32vector sc -1))
          (set! (expert-slab-split-ind-table-t2-slot-eid t) (make-s32vector sc -1))
          #t)
        #f))))

(def (expert-slab-split-ind-set-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (set! (expert-slab-split-ind-table-surge-cap-extra (:- tbl expert-slab-split-ind-table))
      (fxmax 0 extra)))
  (void))

(def (expert-slab-split-ind-set-q2-surge-cap-extra! tbl (extra : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (set! (expert-slab-split-ind-table-q2-surge-cap-extra (:- tbl expert-slab-split-ind-table))
      (fxmax 0 extra)))
  (void))

;; Strict unbind-before-overwrite + Tier-1 & Q4 Surge dominance + Q2 Surge Bit-63 restore!
;; Restores Bit-63 `Q2` Surge pointers (when `q2-restore-fn` reports residency) or clears
;; `e2addr_{g,u,d}[old-li][old-eid]` to 0 BEFORE overwriting Tier-2 ring slot `s`,
;; strictly preserving Tier-1 and Q4 Surge pointers whenever `(old-li, old-eid)` is resident.
(def (expert-slab-split-ind-t2-unbind-slot!
       tbl prog pool (s : :fixnum) (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-split-ind-table? tbl)
             (pre-wired-pool-state? pool))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (when (and (not (expert-slab-split-ind-table-closed? t))
                 (expert-slab-split-ind-table-t2-ready? t)
                 (fx>= s 0) (fx< s (expert-slab-split-ind-table-t2-sc t)))
        (let* ((slv (expert-slab-split-ind-table-t2-slot-layer t))
               (sev (expert-slab-split-ind-table-t2-slot-eid t))
               (oli (s32vector-ref slv s))
               (oe  (s32vector-ref sev s)))
          (when (and (fx>= oli 0) (fx>= oe 0))
            (s32vector-set! slv s -1)
            (s32vector-set! sev s -1)
            (when (and (fx< (pre-wired-pool-lookup-slot pool oli oe) 0)
                       (or (not (procedure? surge-lookup-fn))
                           (fx< (:- (surge-lookup-fn oli oe) :fixnum) 0)))
              (unless (and (procedure? q2-restore-fn) (q2-restore-fn oli oe))
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) oli) oe +dev-buf-dummy+)
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) oli) oe +dev-buf-dummy+)
                (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) oli) oe +dev-buf-dummy+))
              (set! (expert-slab-split-ind-table-t2-evicts t)
                (fx+ (expert-slab-split-ind-table-t2-evicts t) 1))))))))
  (void))

;; Publish newly staged Tier-2 ring slot `s` into `e2addr_{g,u,d}[li][eid]`
;; strictly when `(li, eid)` is NOT already resident in Tier-1 or Q4 Elastic Surge.
(def (expert-slab-split-ind-t2-bind-slot!
       tbl prog pool (s : :fixnum) (li : :fixnum) (eid : :fixnum)
       (surge-lookup-fn #f) (q2-restore-fn #f)) => :void
  (when (and (expert-slab-split-ind-table? tbl)
             (pre-wired-pool-state? pool))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (when (and (not (expert-slab-split-ind-table-closed? t))
                 (expert-slab-split-ind-table-t2-ready? t)
                 (fx>= s 0) (fx< s (expert-slab-split-ind-table-t2-sc t))
                 (fx>= li 0) (fx< li (expert-slab-split-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-split-ind-table-n-experts t))
                 (fx< (pre-wired-pool-lookup-slot pool li eid) 0)
                 (or (not (procedure? surge-lookup-fn))
                     (fx< (:- (surge-lookup-fn li eid) :fixnum) 0)))
        (let ((oli (s32vector-ref (expert-slab-split-ind-table-t2-slot-layer t) s))
              (oe  (s32vector-ref (expert-slab-split-ind-table-t2-slot-eid t) s)))
          (when (and (fx>= oli 0) (fx>= oe 0) (not (and (fx= oli li) (fx= oe eid))))
            (expert-slab-split-ind-t2-unbind-slot! tbl prog pool s surge-lookup-fn q2-restore-fn)))
        (let ((tmp2 (expert-slab-split-ind-table-t2-tmp2 t)))
          (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) eid
            (+ (expert-slab-split-ind-table-t2-base-g t) (* s (expert-slab-split-ind-table-t2-gs t))) tmp2)
          (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) eid
            (+ (expert-slab-split-ind-table-t2-base-u t) (* s (expert-slab-split-ind-table-t2-us t))) tmp2)
          (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) eid
            (+ (expert-slab-split-ind-table-t2-base-d t) (* s (expert-slab-split-ind-table-t2-ds t))) tmp2)
          (s32vector-set! (expert-slab-split-ind-table-t2-slot-layer t) s li)
          (s32vector-set! (expert-slab-split-ind-table-t2-slot-eid t) s eid)
          (set! (expert-slab-split-ind-table-t2-binds t)
            (fx+ (expert-slab-split-ind-table-t2-binds t) 1))))))
  (void))

;; Strict 3-tensor unbind-before-free (`S4`): zero ALL three GPU addresses BEFORE unbind!
(def (expert-slab-split-ind-sync-unbind! tbl prog (li : :fixnum) (slot : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let* ((t   (:- tbl expert-slab-split-ind-table))
           (sev (:- (vector-ref (expert-slab-split-ind-table-slot-eids-by-layer t) li) :s32vector)))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (let ((old (s32vector-ref sev slot)))
          (when (fx>= old 0)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) old +dev-buf-dummy+)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) old +dev-buf-dummy+)
            (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) old +dev-buf-dummy+)
            (s32vector-set! sev slot -1))))))
  (void))

(def (expert-slab-split-ind-sync-bind!
       tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum)
       (gwid : :fixnum) (uwid : :fixnum) (dwid : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let* ((t   (:- tbl expert-slab-split-ind-table))
           (sev (:- (vector-ref (expert-slab-split-ind-table-slot-eids-by-layer t) li) :s32vector)))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) eid (bitwise-ior +dev-buf-weight+ gwid))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) eid (bitwise-ior +dev-buf-weight+ uwid))
      (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) eid (bitwise-ior +dev-buf-weight+ dwid))
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))
      (when (expert-slab-split-ind-table-t2-ready? t)
        (let ((slv (expert-slab-split-ind-table-t2-slot-layer t))
              (sev2 (expert-slab-split-ind-table-t2-slot-eid t))
              (sc  (expert-slab-split-ind-table-t2-sc t)))
          (do ((s 0 (fx+ s 1))) ((fx>= s sc))
            (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
              (s32vector-set! slv s -1)
              (s32vector-set! sev2 s -1)))))))
  (void))

;; Direct 64-bit GPU virtual address Tier-1 bind for LUMI `F_NOCACHE` fixed GPU slabs (`0` `mmap` handles).
(def (expert-slab-split-ind-sync-bind-u64!
       tbl prog (li : :fixnum) (slot : :fixnum) (eid : :fixnum)
       (ga : :integer) (ua : :integer) (da : :integer)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let* ((t    (:- tbl expert-slab-split-ind-table))
           (sev  (:- (vector-ref (expert-slab-split-ind-table-slot-eids-by-layer t) li) :s32vector))
           (tmp2 (expert-slab-split-ind-table-t2-tmp2 t)))
      (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) eid ga tmp2)
      (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) eid ua tmp2)
      (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) eid da tmp2)
      (when (and (fx>= slot 0) (fx< slot (s32vector-length sev)))
        (s32vector-set! sev slot eid))
      (when (expert-slab-split-ind-table-t2-ready? t)
        (let ((slv  (expert-slab-split-ind-table-t2-slot-layer t))
              (sev2 (expert-slab-split-ind-table-t2-slot-eid t))
              (sc   (expert-slab-split-ind-table-t2-sc t)))
          (do ((s 0 (fx+ s 1))) ((fx>= s sc))
            (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
              (s32vector-set! slv s -1)
              (s32vector-set! sev2 s -1)))))))
  (void))

;; Direct 64-bit GPU address bind/unbind for Elastic Surge Slab experts (`0` Tier-1 slot mutation!).
(def (expert-slab-split-ind-sync-bind-surge-u64!
       tbl prog (li : :fixnum) (eid : :fixnum)
       (ga : :integer) (ua : :integer) (da : :integer)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let* ((t    (:- tbl expert-slab-split-ind-table))
           (tmp2 (expert-slab-split-ind-table-t2-tmp2 t)))
      (when (and (fx>= li 0) (fx< li (expert-slab-split-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-split-ind-table-n-experts t)))
        (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) eid ga tmp2)
        (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) eid ua tmp2)
        (%write-u64-e2addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) eid da tmp2)
        (when (expert-slab-split-ind-table-t2-ready? t)
          (let ((slv  (expert-slab-split-ind-table-t2-slot-layer t))
                (sev2 (expert-slab-split-ind-table-t2-slot-eid t))
                (sc   (expert-slab-split-ind-table-t2-sc t)))
            (do ((s 0 (fx+ s 1))) ((fx>= s sc))
              (when (and (fx= (s32vector-ref slv s) li) (fx= (s32vector-ref sev2 s) eid))
                (s32vector-set! slv s -1)
                (s32vector-set! sev2 s -1))))))))
  (void))

(def (expert-slab-split-ind-sync-unbind-eid!
       tbl prog (li : :fixnum) (eid : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (when (and (fx>= li 0) (fx< li (expert-slab-split-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-split-ind-table-n-experts t)))
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) li) eid +dev-buf-dummy+)
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) li) eid +dev-buf-dummy+)
        (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) li) eid +dev-buf-dummy+))))
  (void))

(def (%find-seg-tpl (enc : graph-tape-encoder) tu8)
  (let ((found #f))
    (hash-for-each
      (lambda (_k v)
        (when (and (not found) (compiled-tape-template? v)
                   (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) tu8))
          (set! found v)))
      (graph-tape-encoder-tape-cache enc))
    found))

;; Read 32-bit immediate value bound to Metal buffer slot `target-slot` in a 256B dispatch record.
(def (%rec-imm-u32 (tape : :u8vector) (rec-off : :fixnum) (target-slot : :fixnum) (default-val : :fixnum)) => :fixnum
  (let ((ni (fxmin 8 (##u8vector-ref tape (fx+ rec-off 41)))))
    (let lp ((i 0))
      (if (fx>= i ni)
        default-val
        (if (fx= (##u8vector-ref tape (fx+ rec-off 152 i)) target-slot)
          (let ((ioff (##u8vector-ref tape (fx+ rec-off 160 i)))
                (blen (##u8vector-ref tape (fx+ rec-off 168 i))))
            (if (and (fx>= blen 4) (fx<= (fx+ ioff 4) 64))
              (:- (u8-ref-u32-le tape (fx+ rec-off 176 ioff)) :fixnum)
              default-val))
          (lp (fx+ i 1)))))))

;; Patch & byte-verify all stateful recurrent records inside `[boff .. boff + nd*256)`:
;;   - `B = 1`: patches `conv1d`, `gdn_b1`, `ple_conv` to `_gated` PSOs; fail-closed on un-gated `gdn_b`.
;;   - `2 <= B <= 8` (`PhaseADeterministicLeverageSafety.lean` `splitIndRecurrentOpSafe`):
;;     patches `conv1d` to `_gated` AND requires `ro_flag & 1 != 0`; requires `gate_act & 2 != 0`
;;     (`write_s == false`) on `gdn_narrow` / `gdn_b`; permits statically read-only `gdn_tree_narrow`;
;;     patches `ple_conv` to `_gated`; fails closed BEFORE GPU submission on ANY mutating GDN op!
(def (%patch-seg-recurrent-gates!
       (tbl : expert-slab-split-ind-table) (B : :fixnum) (tape : :u8vector) (boff : :fixnum) (nd : :fixnum) (h-mf : :fixnum)) => :boolean
  (if (not (expert-slab-split-ind-table-has-recurrent? tbl))
    #t
    (let ((p-co   (expert-slab-split-ind-table-pso-conv-orig tbl))
          (p-cg   (expert-slab-split-ind-table-pso-conv-gated tbl))
          (p-cl2o (expert-slab-split-ind-table-pso-conv-l2-orig tbl))
          (p-cl2g (expert-slab-split-ind-table-pso-conv-l2-gated tbl))
          (p-go   (expert-slab-split-ind-table-pso-gdn-orig tbl))
          (p-gg   (expert-slab-split-ind-table-pso-gdn-gated tbl))
          (p-gfb  (expert-slab-split-ind-table-pso-gdn-fb tbl))
          (p-gfbg (expert-slab-split-ind-table-pso-gdn-fb-gated tbl))
          (p-gn   (expert-slab-split-ind-table-pso-gdn-narrow tbl))
          (p-gng  (expert-slab-split-ind-table-pso-gdn-narrow-gated tbl))
          (p-gt   (expert-slab-split-ind-table-pso-gdn-tree-narrow tbl))
          (p-gc16 (expert-slab-split-ind-table-pso-gdn-c16 tbl))
          (p-gc16g (expert-slab-split-ind-table-pso-gdn-c16-gated tbl))
          (p-po   (expert-slab-split-ind-table-pso-ple-orig tbl))
          (p-pg   (expert-slab-split-ind-table-pso-ple-gated tbl))
          (b1?    (fx= B 1))
          (bg-ok? (expert-slab-split-ind-table-gated-batch-rec-ready? tbl))
          (append-mf!
            (lambda (rec-off new-pso slot-idx)
              (let ((nb (##u8vector-ref tape (fx+ rec-off 40))))
                (if (fx>= nb 12)
                  #f
                  (begin
                    (u8-put-u32-le! tape (fx+ rec-off 4) new-pso)
                    (u8-put-u32-le! tape (fx+ rec-off 44 (fx* nb 4)) h-mf)
                    (u8-put-u32-le! tape (fx+ rec-off 92 (fx* nb 4)) 0)
                    (##u8vector-set! tape (fx+ rec-off 140 nb) slot-idx)
                    (##u8vector-set! tape (fx+ rec-off 40) (fx+ nb 1))
                    #t))))))
      (let lp ((r 0))
        (if (fx>= r nd)
          #t
          (let* ((off  (fx+ boff (fx* r +dev-disp-bytes+)))
                 (kind (u8-ref-u32-le tape off))
                 (pso  (u8-ref-u32-le tape (fx+ off 4))))
            (cond
              ((not (or (fx= kind +dev-disp-tg+) (fx= kind +dev-disp-threads+)))
               (lp (fx+ r 1)))
              ((and (fx>= p-gc16 0) (fx= pso p-gc16))
               ;; Patch mutating `c16_b` to miss-flag-gated `c16_b_gated`!
               (and (not b1?) bg-ok? (fx>= p-gc16g 0) (fx<= B +split-ind-max-batch+)
                    (append-mf! off p-gc16g 14)
                    (lp (fx+ r 1))))
              ((and (fx>= p-co 0) (fx= pso p-co))
               (and (or b1? bg-ok? (not (fx= (fxand (%rec-imm-u32 tape off 7 0) 1) 0)))
                    (append-mf! off p-cg 8)
                    (lp (fx+ r 1))))
              ((and (fx>= p-cl2o 0) (fx= pso p-cl2o))
               (let ((ro? (not (fx= (fxand (%rec-imm-u32 tape off 7 0) 1) 0))))
                 (if (fx>= p-cl2g 0)
                   (and (or b1? bg-ok? ro?)
                        (append-mf! off p-cl2g 11)
                        (lp (fx+ r 1)))
                   (and (not b1?) ro? (lp (fx+ r 1))))))
              ((and (fx>= p-po 0) (fx= pso p-po))
               (and (append-mf! off p-pg 15) (lp (fx+ r 1))))
              ((and (fx>= p-go 0) (fx= pso p-go))
               (and b1? (append-mf! off p-gg 12) (lp (fx+ r 1))))
              ((and (fx>= p-gt 0) (fx= pso p-gt))
               (lp (fx+ r 1))) ;; `mg_gdn_recurrence_tree_narrow_b`: statically `const S_all` (0 writes)
              ((and (fx>= p-gn 0) (fx= pso p-gn))
               ;; Read-only (`gate_act & 2 != 0`) has 0 DRAM writes; mutating (`gate_act & 2 == 0`)
               ;; patches to miss-flag-gated `mg_gdn_recurrence_narrow_b_gated` (slot 13)!
               (if (not (fx= (fxand (%rec-imm-u32 tape off 11 0) 2) 0))
                 (and (not b1?) (fx<= B +split-ind-max-batch+) (lp (fx+ r 1)))
                 (and (not b1?) bg-ok? (fx>= p-gng 0) (fx<= B +split-ind-max-batch+)
                      (append-mf! off p-gng 13)
                      (lp (fx+ r 1)))))
              ((and (fx>= p-gfb 0) (fx= pso p-gfb))
               ;; Read-only (`gate_act & 2 != 0`) has 0 DRAM writes; mutating (`gate_act & 2 == 0`)
               ;; patches to miss-flag-gated `mg_gdn_recurrence_b_gated`!
               (if (not (fx= (fxand (%rec-imm-u32 tape off 11 0) 2) 0))
                 (and (not b1?) (fx<= B +split-ind-max-batch+) (lp (fx+ r 1)))
                 (and (not b1?) bg-ok? (fx>= p-gfbg 0) (fx<= B +split-ind-max-batch+)
                      (append-mf! off p-gfbg 14)
                      (lp (fx+ r 1)))))
              (else (lp (fx+ r 1))))))))))

(def (%pso-in-s32v? (pso : :fixnum) (v : :s32vector)) => :boolean
  (let ((n (s32vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #f)
            ((fx= (s32vector-ref v i) pso) #t)
            (else (lp (fx+ i 1)))))))

;; Assemble `B in 1..8` superblock `[s .. e]` with post-`A_l` residual checkpoints
;; (`save-res[li * max-ind-b * rb .. + B*rb)`), gated/read-only recurrent PSOs,
;; per-layer concurrent DAG compilation, fused 1-TG plan/gate,
;; and compact 4-warp MoE down-accumulation.
