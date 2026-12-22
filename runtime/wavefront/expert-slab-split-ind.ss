;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
;;;
;;; Recurrent-Safe Single-CB Metal 3 GPU-Resident Split-MoE Indirect Dispatch
;;; Engine (`Qwen4-35B-A3B` & any split-tensor hybrid GDN + PLE + QSA MoE graph).
;;;
;;; Architectural Guarantees (`GdnSingleCbRecurrentExactness.lean`):
;;;   1. Single-Execution Recurrent Conservation (`S1`):
;;;      Patches `mg_ple_gate_and_conv_b`, `mg_gdn_conv1d_silu_b`, and
;;;      `mg_gdn_recurrence_b1` inside cached superblock tapes to their
;;;      miss-flag-gated `*_gated` PSOs (`<= 12` bufs ABI). If layer `m` misses
;;;      and writes `miss_flag[0] = m + 1`, every layer `l > m` skips all
;;;      recurrent state mutations (`0` mutations to `ple_hist`, `conv_state`, `S`).
;;;   2. Exact Post-Attn Residual Checkpoint (`S2`/`S3`):
;;;      Blits `b_res -> save_res[l]` (`b_h4` 32 KiB on HC, `b_x` on standard)
;;;      strictly at `moe_entry_op[l]` (AFTER `A_l` completes, BEFORE `M_l`).
;;;      On miss at layer `m`, CPU restores `b_res <- save_res[m]`, runs ONLY
;;;      stateless `M_m` (`moe_entry_op[m] .. layer_end_op[m]`) via exact 2-tier
;;;      staging, and resumes forward at `layer_end_op[m]` (`0` re-execution of `A_m`!).
;;;   3. 3-Tensor Unbind-Before-Free (`S4`):
;;;      Clears `e2addr_g[old]`, `e2addr_u[old]`, and `e2addr_d[old]` to `0ULL`
;;;      strictly BEFORE `gpu-prog-unbind-weight-slice!`.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model hardcodes, ZERO raw mutexes.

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

(export
  (struct-out expert-slab-split-ind-table)
  expert-slab-split-ind-create!
  expert-slab-split-ind-attach-t2-ring!
  expert-slab-split-ind-t2-unbind-slot!
  expert-slab-split-ind-t2-bind-slot!
  expert-slab-split-ind-sync-unbind!
  expert-slab-split-ind-sync-bind!
  expert-slab-split-ind-try-submit!
  expert-slab-split-ind-try-submit-b1!
  expert-slab-split-ind-batch-ready?
  expert-slab-split-ind-batch-1cb-hits expert-slab-split-ind-batch-sb-compiles expert-slab-split-ind-sb-misses
  split-ind-mark-recur-saved-flag
  split-ind-full-1cb-batch-admissible?
  split-ind-suffix-slice-nd
  split-ind-plan-admit-floor
  split-ind-plan-row-admitted?
  split-ind-plan-resume-admissible?
  split-ind-plan-select-non-t1
  current-split-ind-plan-resume-stager
  expert-slab-split-ind-close!
  expert-slab-split-ind-stats)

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
   (pso-gu-gg-v : :s32vector) (pso-dn-gg-v : :s32vector)
   (gg-bk-valid-buf : :fixnum) (gg-wsrc-t1-buf : :fixnum)
   ;; Read-only entropy stratum counters for live silicon telemetry
   (ultra-calm-waves : :fixnum) (calm-waves : :fixnum) (active-waves : :fixnum)
   ;; Hardware-Indirect Zero-Waste Single-Encoder Superblock
   (ind-gate-ready? : :boolean) (pso-args-init : :fixnum) (pso-args-gate : :fixnum)
   (args-src-buf : :fixnum) (args-live-buf : :fixnum) (ind-gate-waves : :fixnum)
   ;; Concurrent DAG Superblock + Fused 1-TG Plan + Compact 4-Warp MoE
   (compact-plan-ready? : :boolean) (pso-plan : :fixnum)
   (pso-gu-cmp-v : :s32vector) (pso-dn-cmp-v : :s32vector)
   (kept-bk-buf : :fixnum) (row-kept-buf : :fixnum)
   (compact-plan-waves : :fixnum) (conc-dag-tapes : :fixnum) (conc-dag-bars-saved : :fixnum)
   (in-place-plan-resumes : :fixnum)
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

(def (%resolve-split-gg-1cb-psos prog (nl : :fixnum) (lays : :vector) gu-type-fn dn-type-fn)
  (let ((pc (gpu-prog-resolve-pso! prog 1 "mg_moe_coalesce_res_1cb" -1 0 0 0 0))
        (pr (gpu-prog-resolve-pso! prog 1 "mg_moe_reduce_k_renorm_f32" -1 0 0 0 0))
        (gv (make-s32vector nl -1))
        (dv (make-s32vector nl -1)))
    (if (or (fx< pc 0) (fx< pr 0))
      (values #f -1 -1 gv dv)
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
              (begin (s32vector-set! gv l pg) (s32vector-set! dv l pd))
              (set! ok? #f))))
        (values ok? pc pr gv dv)))))

(def (expert-slab-split-ind-create!
       prog (nl : :fixnum) (E : :fixnum) (K : :fixnum) (cap : :fixnum)
       (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure)
       (lay-gu-type-fn : :procedure) (lay-dn-type-fn : :procedure))
  (let-values (((pso-ok? p-gu-v p-dn-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0))
                  (%resolve-split-ind-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f (make-s32vector 0) (make-s32vector 0))))
               ((gg-pso-ok? p-coal1 p-redr p-gug-v p-dng-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0))
                  (%resolve-split-gg-1cb-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f -1 -1 (make-s32vector 0) (make-s32vector 0))))
               ((lay-ok? b-res res-bytes entries ends)
                (%discover-layout prog lays lay-router-fn lay-merge-fn)))
    (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
           (has-ple? (and (gpu-prog-has-ple? prog) #t))
           (p-co     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0) -1))
           (p-cg     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b_gated" -1 0 0 0 0) -1))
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
                          (%resolve-split-ind-compact-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)))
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
                  p-gu-v p-dn-v p-co p-cg p-go p-gg p-gfb p-gfbg p-gn p-gng p-gt p-gc16 p-gc16g p-po p-pg
                  gbufs ubufs dbufs wbufs seids mflag
                  (make-u32vector 1 0) (make-u32vector 1 0)
                  (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
                  (make-hash-table) #f -1 0 0 0 0 0 0 0 8 0 -1
                  #f 0 0 0 0 0 0 0 (make-s32vector 0 -1) (make-s32vector 0 -1) 0 0 (make-u32vector 2 0)
                  gg-ok? p-coal1 p-redr p-gug-v p-dng-v gg-bkv gg-ws
                  0 0 0
                  ig-ok? p-ai p-ag asrc alive 0
                  cmp-ok? p-plan p-guc-v p-dnc-v kbk rkr 0 0 0 0
                  #f)))))))))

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

;; Strict unbind-before-overwrite + Tier-1 dominance!
;; Clears `e2addr_{g,u,d}[old-li][old-eid]` to 0 BEFORE overwriting Tier-2 ring slot `s`,
;; strictly preserving Tier-1 pointers whenever `(old-li, old-eid)` was promoted to Tier-1.
(def (expert-slab-split-ind-t2-unbind-slot! tbl prog pool (s : :fixnum)) => :void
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
            (when (fx< (pre-wired-pool-lookup-slot pool oli oe) 0)
              (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-g-bufs t) oli) oe +dev-buf-dummy+)
              (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs t) oli) oe +dev-buf-dummy+)
              (gpu-prog-write-handle-gpu-addr! prog (s32vector-ref (expert-slab-split-ind-table-e2addr-d-bufs t) oli) oe +dev-buf-dummy+)
              (set! (expert-slab-split-ind-table-t2-evicts t)
                (fx+ (expert-slab-split-ind-table-t2-evicts t) 1))))))))
  (void))

;; Publish newly staged Tier-2 ring slot `s` into `e2addr_{g,u,d}[li][eid]`
;; strictly when `(li, eid)` is NOT already resident in Tier-1.
(def (expert-slab-split-ind-t2-bind-slot! tbl prog pool (s : :fixnum) (li : :fixnum) (eid : :fixnum)) => :void
  (when (and (expert-slab-split-ind-table? tbl)
             (pre-wired-pool-state? pool))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (when (and (not (expert-slab-split-ind-table-closed? t))
                 (expert-slab-split-ind-table-t2-ready? t)
                 (fx>= s 0) (fx< s (expert-slab-split-ind-table-t2-sc t))
                 (fx>= li 0) (fx< li (expert-slab-split-ind-table-n-layers t))
                 (fx>= eid 0) (fx< eid (expert-slab-split-ind-table-n-experts t))
                 (fx< (pre-wired-pool-lookup-slot pool li eid) 0))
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
(def (%assemble-sb-core!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum) (root-b : :fixnum)
       (want-ig? : :boolean)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (let* ((cnt     (fx+ (fx- e s) 1))
         (entries (expert-slab-split-ind-table-moe-entry-ops tbl))
         (ends    (expert-slab-split-ind-table-layer-end-ops tbl))
         (p-gu-v  (expert-slab-split-ind-table-pso-gu-ind-v tbl))
         (p-dn-v  (expert-slab-split-ind-table-pso-dn-ind-v tbl))
         (p-guc-v (expert-slab-split-ind-table-pso-gu-cmp-v tbl))
         (p-dnc-v (expert-slab-split-ind-table-pso-dn-cmp-v tbl))
         (p-plan  (expert-slab-split-ind-table-pso-plan tbl))
         (p-ag    (expert-slab-split-ind-table-pso-args-gate tbl))
         (lay0    (vector-ref lvec s))
         (need-mt (* B (:- (lay-K-fn lay0) :fixnum) (:- (lay-H-fn lay0) :fixnum) 4))
         (_mt     (when (and (fx>= B 9) (expert-slab-split-ind-table-gg-1cb-ready? tbl)
                             (< (gpu-program-moe-tmp-bytes prog) need-mt))
                    (gpu-prog-ensure-moe-tmp-bytes! prog need-mt)))
         (bkt-id  (gpu-program-moe-buckets-buf prog))
         (ymp-id  (gpu-program-moe-tmp-buf prog))
         (use-gg? (and (fx>= B 9)
                       (expert-slab-split-ind-table-gg-1cb-ready? tbl)
                       (fx>= bkt-id 0) (fx>= ymp-id 0)
                       (>= (gpu-program-moe-tmp-bytes prog) need-mt)))
         (use-ig?  (and want-ig? (not use-gg?) (expert-slab-split-ind-table-ind-gate-ready? tbl)))
         (use-cmp? (and use-ig? (expert-slab-split-ind-table-compact-plan-ready? tbl)))
         (use-conc? (and use-ig? (wavefront-inram-concurrent-dag-enabled?)))
         (moe-nd  (cond (use-gg? 4) (use-ig? 3) (else 2)))
         (gbufs   (expert-slab-split-ind-table-e2addr-g-bufs tbl))
         (ubufs   (expert-slab-split-ind-table-e2addr-u-bufs tbl))
         (dbufs   (expert-slab-split-ind-table-e2addr-d-bufs tbl))
         (wbufs   (expert-slab-split-ind-table-eff-w-bufs tbl))
         (h-mf    (%h-dev (expert-slab-split-ind-table-miss-flag-buf tbl)))
         (h-res   (%h-dev (expert-slab-split-ind-table-b-res tbl)))
         (h-sres  (%h-dev (expert-slab-split-ind-table-save-res-buf tbl)))
         (h-asrc  (if use-ig? (%h-dev (expert-slab-split-ind-table-args-src-buf tbl)) 0))
         (h-alive (if use-ig? (%h-dev (expert-slab-split-ind-table-args-live-buf tbl)) 0))
         (h-kbk   (if use-cmp? (%h-dev (expert-slab-split-ind-table-kept-bk-buf tbl)) 0))
         (h-rkr   (if use-cmp? (%h-dev (expert-slab-split-ind-table-row-kept-buf tbl)) 0))
         (rb      (expert-slab-split-ind-table-res-bytes tbl))
         (max-b   (expert-slab-split-ind-table-max-ind-b tbl))
         (b-rb    (fx* B rb))
         (l-str   (fx* max-b rb))
         (segs    '())
         (tot-nd  (if use-ig? 2 1)))
    (let lp ((k 0) (cur-op blk-lo))
      (if (fx>= k cnt)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op blk-hi B pos0 blk-lm? akb)))
          (let ((last-li (:- (lay-idx-fn (vector-ref lvec e)) :fixnum)))
            (set! segs (cons (vector 'seg-post tu8 nd last-li) segs))
            (set! tot-nd (fx+ tot-nd nd))))
        (let* ((lay   (vector-ref lvec (fx+ s k)))
               (li    (:- (lay-idx-fn lay) :fixnum))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
               (mlo   (:- (lay-merge-lo-fn lay) :fixnum))
               (me    (s32vector-ref entries li)))
          (if (and (not use-ig?) (fx>= me cur-op) (fx< me gu-op))
            (begin
              (when (fx> me cur-op)
                (let-values (((u1 n1 _s1) (graph-tape-compile-or-patch-range! enc cur-op me B pos0 #f akb)))
                  (set! segs (cons (vector 'seg u1 n1) segs)) (set! tot-nd (fx+ tot-nd n1))))
              (set! segs (cons (vector 'svx li) segs)) (set! tot-nd (fx+ tot-nd 1))
              (let-values (((u2 n2 _s2) (graph-tape-compile-or-patch-range! enc me gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg u2 n2) segs)))
                (set! tot-nd (fx+ tot-nd (fx+ n2 moe-nd)))))
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
              (set! segs (cons (vector 'moe lay) (cons (vector 'seg-pre tu8 nd li) segs)))
              (set! tot-nd (fx+ tot-nd (fx+ nd moe-nd)))))
          (if (fx< (fx+ k 1) cnt)
            (let ((le (s32vector-ref ends li)))
              (if (and (fx> le mlo) (fx<= le blk-hi))
                (let-values (((u3 n3 _s3) (graph-tape-compile-or-patch-range! enc mlo le B pos0 #f akb)))
                  (set! segs (cons (vector 'mark (fx+ k 1)) (cons (vector 'seg-post u3 n3 li) segs)))
                  (set! tot-nd (fx+ tot-nd n3))
                  (lp (fx+ k 1) le))
                (begin
                  (set! segs (cons (vector 'mark (fx+ k 1)) segs))
                  (lp (fx+ k 1) mlo))))
            (lp (fx+ k 1) mlo)))))
    (let* ((tape    (%ensure-tape! tbl (fx+ tot-nd 16)))
           (dnodes  (if use-conc? (make-vector (fx+ tot-nd 16) #f) #f))
           (cur     0) (p0-acc '()) (p1-acc '()) (fl-acc '())
           (sd-v    (make-s32vector cnt (if use-ig? 2 1)))
           (ok-tpl? #t) (ok-g? #t))
      (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (when dnodes (vector-set! dnodes 0 (make-dag-node '() '() #t)))
      (if use-ig?
        (begin
          (pack-gpu-dispatch-256b! tape 1 +dev-disp-tg+ (expert-slab-split-ind-table-pso-args-init tbl) 1 1 1 256 1 1
            (list (list 0 h-asrc) (list 1 h-alive))
            (list (list 2 0)))
          (when dnodes (vector-set! dnodes 1 (make-dag-node '() '() #t)))
          (set! cur 2))
        (set! cur 1))
      (for-each
        (lambda (it)
          (when ok-g?
            (case (vector-ref it 0)
              ((mark)
               (s32vector-set! sd-v (vector-ref it 1) cur))
              ((seg seg-pre seg-post)
               (let* ((pre?    (eq? (vector-ref it 0) 'seg-pre))
                      (post?   (eq? (vector-ref it 0) 'seg-post))
                      (seg-li  (if (or pre? post?) (:- (vector-ref it 3) :fixnum) -1))
                      (su      (vector-ref it 1))
                      (nd      (vector-ref it 2)))
                 (when (fx> nd 0)
                   (let ((boff (fx* cur +dev-disp-bytes+))
                         (snv  (and dnodes (graph-tape-dag-lookup su))))
                     (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape boff)
                     (unless (%patch-seg-recurrent-gates! tbl B tape boff nd h-mf)
                       (set! ok-g? #f))
                     (when (and ok-g? dnodes)
                       (let ((al-acc (cond
                                       ((and pre? use-ig?)  (make-dag-access h-alive (fx* 2 seg-li)))
                                       ((and post? use-ig?) (make-dag-access h-alive (fx+ (fx* 2 seg-li) 1)))
                                       (else #f))))
                         (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                           (let ((dn0 (if (and (vector? snv) (fx< j (vector-length snv)))
                                        (vector-ref snv j)
                                        (dag-extract-conservative-node tape (fx+ cur j)))))
                             (vector-set! dnodes (fx+ cur j)
                               (if (and al-acc (not (dag-node-hard-fence? dn0)))
                                 (make-dag-node (cons al-acc (dag-node-reads dn0))
                                                (dag-node-writes dn0) #f)
                                 dn0))))))
                     (when (and ok-g? ok-tpl?)
                       (let ((tpl (%find-seg-tpl enc su)))
                         (if tpl
                           (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                 (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                             (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
                               (set! p0-acc (cons (fx+ boff (u32vector-ref v0 j)) p0-acc)))
                             (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
                               (set! p1-acc (cons (fx+ boff (u32vector-ref v1 j)) p1-acc))))
                           (set! ok-tpl? #f))))
                     (set! cur (fx+ cur nd))))))
              ((svx)
               (pack-gpu-dispatch-256b! tape cur +dev-disp-blit-copy+ 0 b-rb 0 0 0 0 0
                 (list (list 0 h-res 0) (list 1 h-sres (fx* (vector-ref it 1) l-str))) '())
               (when dnodes (vector-set! dnodes cur (make-dag-node '() '() #t)))
               (set! cur (fx+ cur 1)))
              ((moe)
               (let* ((lay  (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                      (H    (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                      (E    (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum))
                      (act  (:- (lay-act-fn lay) :fixnum))
                      (kmin (fxmax 1 (fxmin K kmin-root)))
                      (mpk  (fxior (fxarithmetic-shift-left li 16)
                                   (fxior (fxarithmetic-shift-left (fxand kmin 255) 8)
                                          (fxior (fxarithmetic-shift-left (fxand root-b 63) 2)
                                                 (fxand act 3)))))
                      (h-e2g (%h-dev (s32vector-ref gbufs li)))
                      (h-e2u (%h-dev (s32vector-ref ubufs li)))
                      (h-e2d (%h-dev (s32vector-ref dbufs li)))
                      (h-ew  (%h-dev (s32vector-ref wbufs li)))
                      (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                      (h-tw  (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                      (h-hm  (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                      (h-ma  (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                      (h-ym  (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                      (al-pre  (and use-ig? (make-dag-access h-alive (fx* 2 li))))
                      (al-post (and use-ig? (make-dag-access h-alive (fx+ (fx* 2 li) 1)))))
                 (set! fl-acc (cons (fx* cur +dev-disp-bytes+) fl-acc))
                 (cond
                   (use-gg?
                    ;; 4-dispatch GPU-side 1-CB AMX Grouped-GEMM (`9 <= B <= 64` closed-set shortlist)
                    (let ((h-bkt (%h-dev bkt-id))
                          (h-ymp (%h-dev ymp-id))
                          (h-bkv (%h-dev (expert-slab-split-ind-table-gg-bk-valid-buf tbl)))
                          (h-ws  (%h-dev (expert-slab-split-ind-table-gg-wsrc-t1-buf tbl)))
                          (cmpk  (fxior (fxarithmetic-shift-left li 16)
                                        (fxior (fxarithmetic-shift-left (fxand kmin 255) 8)
                                               (fxior (fxarithmetic-shift-left (fxand root-b 63) 2)
                                                      (if (and (fx> (graph-tape-encoder-shortlist-len enc) 0)
                                                               (fx< fl-root-q16 52429))
                                                        1 0))))))
                      (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (expert-slab-split-ind-table-pso-coal-1cb tbl) 1 1 1 128 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                              (list 4 h-bkt) (list 5 h-bkv) (list 6 h-mf))
                        (list (list 7 B) (list 8 K) (list 9 E) (list 10 ff-e) (list 11 H) (list 12 fl-root-q16) (list 13 cmpk)))
                      (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref (expert-slab-split-ind-table-pso-gu-gg-v tbl) li) 0 0 0 128 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 +dev-buf-dummy+) (list 3 +dev-buf-dummy+)
                              (list 4 h-ws) (list 5 h-hm) (list 6 h-bkt) (list 7 h-ma))
                        (list (list 8 H) (list 9 ff-e) (list 10 K) (list 11 act) (list 12 0) (list 13 0))
                        h-bkt 24)
                      (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref (expert-slab-split-ind-table-pso-dn-gg-v tbl) li) 0 0 0 128 1 1
                        (list (list 0 h-e2d) (list 1 +dev-buf-dummy+) (list 2 h-ws) (list 3 h-ma)
                              (list 4 h-bkt) (list 5 h-ymp))
                        (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 0))
                        h-bkt 36)
                      (pack-gpu-dispatch-256b! tape (fx+ cur 3) +dev-disp-tg+ (expert-slab-split-ind-table-pso-redk-renorm tbl) (%cdiv H 256) B 1 256 1 1
                        (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bkv) (list 3 h-ym) (list 4 h-mf))
                        (list (list 5 H) (list 6 K)))
                      (set! cur (fx+ cur 4))))
                   (use-cmp?
                    ;; 1-TG Fused Plan/Gate + Compact Indirect GU + 4-Warp Compact Down
                    (let ((bk-pack (fxior (fxand B #xFFFF) (fxarithmetic-shift-left (fxand K #xFFFF) 16)))
                          (et-pack (fxior (fxand E #xFFFF) (fxarithmetic-shift-left (fxand (%cdiv ff-e 4) #xFFFF) 16))))
                      (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ p-plan 1 1 1 256 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                              (list 4 h-ew) (list 5 h-mf) (list 6 h-kbk) (list 7 h-rkr) (list 8 h-alive))
                        (list (list 9 bk-pack) (list 10 et-pack) (list 11 0) (list 12 0)
                              (list 13 fl-root-q16) (list 14 fl-spec-q16) (list 15 mpk)))
                      (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-guc-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                        (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-hm)
                              (list 4 h-ma) (list 5 h-kbk) (list 6 h-mf))
                        (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 act)))
                      (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-tg+ (s32vector-ref p-dnc-v li) (%cdiv H 4) B 1 128 1 1
                        (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                              (list 4 h-ym) (list 5 h-mf) (list 6 h-kbk) (list 7 h-rkr))
                        (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K)))
                      (when dnodes
                        (vector-set! dnodes cur
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-mf 'all))
                            (list (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-pre al-post) #f))
                        (vector-set! dnodes (fx+ cur 1)
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-hm 'all)
                                  (make-dag-access h-kbk 'all) (make-dag-access h-mf 'all) al-post)
                            (list (make-dag-access h-ma 'all)) #f))
                        (vector-set! dnodes (fx+ cur 2)
                          (make-dag-node
                            (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                  (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-post)
                            (list (make-dag-access h-ym 'all)) #f)))
                      (set! cur (fx+ cur 3))))
                   (use-ig?
                    (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                      (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                            (list 4 h-hm) (list 5 h-ma) (list 6 h-ew) (list 7 h-mf))
                      (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root-q16) (list 13 fl-spec-q16) (list 14 mpk)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ p-ag 1 1 1 256 1 1
                      (list (list 0 h-mf) (list 1 h-alive))
                      (list (list 2 0) (list 3 0)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 2) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%cdiv H 4) B 1 256 1 1
                      (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                            (list 4 h-ym) (list 5 h-mf))
                      (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                    (when dnodes
                      (vector-set! dnodes cur
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all))
                          (list (make-dag-access h-ma 'all) (make-dag-access h-ew 'all) (make-dag-access h-mf 'all)) #f))
                      (vector-set! dnodes (fx+ cur 1)
                        (make-dag-node
                          (list (make-dag-access h-mf 'all))
                          (list al-pre al-post) #f))
                      (vector-set! dnodes (fx+ cur 2)
                        (make-dag-node
                          (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                (make-dag-access h-ew 'all) (make-dag-access h-mf 'all) al-post)
                          (list (make-dag-access h-ym 'all)) #f)))
                    (set! cur (fx+ cur 3)))
                   (else
                    (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                      (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw)
                            (list 4 h-hm) (list 5 h-ma) (list 6 h-ew) (list 7 h-mf))
                      (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root-q16) (list 13 fl-spec-q16) (list 14 mpk)))
                    (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%cdiv H 4) B 1 256 1 1
                      (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-ew)
                            (list 4 h-ym) (list 5 h-mf))
                      (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                    (set! cur (fx+ cur 2)))))))))
        (reverse segs))
      ;; Per-layer concurrent DAG compilation (Gambit SMP parallel)
      (let* ((p0v0 (list->u32vector (reverse p0-acc)))
             (p1v0 (list->u32vector (reverse p1-acc)))
             (flv0 (list->u32vector (reverse fl-acc)))
             (do-conc? (and ok-g? ok-tpl? use-conc? dnodes (not use-gg?) (fx> cur 2))))
        (let-values (((ftape fnd fp0 fp1 ffl fsd conc-used?)
                      (if do-conc?
                        (let* ((nv  (make-vector cur #f))
                               (par (lambda (fn items)
                                      (let* ((v   (list->vector items))
                                             (ln  (vector-length v))
                                             (out (make-vector ln #f)))
                                        (default-ws-pool-for-each-range! 4 ln
                                          (lambda (_wid _scratch lo hi)
                                            (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                              (vector-set! out i (fn (vector-ref v i))))))
                                        (vector->list out)))))
                          (let ((n-cmp 0))
                            (do ((k 0 (fx+ k 1))) ((fx>= k cur))
                              (let ((kd (u8-ref-u32-le tape (fxarithmetic-shift-left k 8))))
                                (when (or (fx= kd 0) (fx= kd 1) (fx= kd 2))
                                  (set! n-cmp (fx+ n-cmp 1))))
                              (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node tape k))))
                            (let-values (((du8 dnd dp0 dp1 dfl dsd nbars nsav)
                                          (dag-compile-concurrent-blocks-with-marks! tape nv p0v0 p1v0 flv0 sd-v par)))
                              ;; Concurrent encoder flush-tax profitability gate (`concurrent_dag_flush_tax_profitability_law`):
                              ;; adopt `MTLDispatchTypeConcurrent` strictly when `>= 35%` barriers are eliminated,
                              ;; avoiding Metal `MTLBarrierScopeBuffers` flush tax on serial-dominated 40-layer chains.
                              (if (dag-concurrent-profitable? n-cmp nbars 35)
                                (begin
                                  (set! (expert-slab-split-ind-table-conc-dag-tapes tbl)
                                    (fx+ (expert-slab-split-ind-table-conc-dag-tapes tbl) 1))
                                  (set! (expert-slab-split-ind-table-conc-dag-bars-saved tbl)
                                    (fx+ (expert-slab-split-ind-table-conc-dag-bars-saved tbl) nsav))
                                  (values du8 dnd dp0 dp1 dfl dsd #t))
                                (values tape cur p0v0 p1v0 flv0 sd-v #f)))))
                        (values tape cur p0v0 p1v0 flv0 sd-v #f))))
          ;; Post-DAG single linear indirect-arg conversion pass:
          ;; assigns contiguous sequential `ind-i` AFTER DAG reordering so `args_live[start_u32..end_u32)`
          ;; strictly covers ALL post-plan ops (and zero pre-plan ops) with ZERO RAW/WAR races!
          (let ((ig-ok?  use-ig?)
                (in-g?   #f)
                (first-g-rec fnd)
                (ind-i   0)
                (src-u32 (if use-ig? (make-u32vector (fx* +split-ind-max-indir-disps+ 3) 0) #f))
                (p-ents  '())
                (g-offs  '()))
            (when (and ok-g? ig-ok?)
              (let ((conv!
                      (lambda (rec-idx)
                        (if (fx>= ind-i +split-ind-max-indir-disps+)
                          (set! ig-ok? #f)
                          (let* ((off  (fx* rec-idx +dev-disp-bytes+))
                                 (kind (u8-ref-u32-le ftape off))
                                 (gx   (u8-ref-u32-le ftape (fx+ off 8)))
                                 (gy   (u8-ref-u32-le ftape (fx+ off 12)))
                                 (gz   (u8-ref-u32-le ftape (fx+ off 16)))
                                 (bx   (u8-ref-u32-le ftape (fx+ off 20)))
                                 (by   (u8-ref-u32-le ftape (fx+ off 24)))
                                 (bz   (u8-ref-u32-le ftape (fx+ off 28))))
                            (cond
                              ((fx= kind +dev-disp-tg+)
                               (let ((u0 (fx* ind-i 3)))
                                 (u32vector-set! src-u32 u0 gx)
                                 (u32vector-set! src-u32 (fx+ u0 1) gy)
                                 (u32vector-set! src-u32 (fx+ u0 2) gz)
                                 (u8-put-u32-le! ftape off +dev-disp-indirect+)
                                 (u8-put-u32-le! ftape (fx+ off 32) h-alive)
                                 (u8-put-u32-le! ftape (fx+ off 36) (fx* ind-i 12))
                                 (set! ind-i (fx+ ind-i 1))))
                              ((fx= kind +dev-disp-threads+)
                               (let ((u0 (fx* ind-i 3)))
                                 (u32vector-set! src-u32 u0 (%cdiv gx bx))
                                 (u32vector-set! src-u32 (fx+ u0 1) (%cdiv gy by))
                                 (u32vector-set! src-u32 (fx+ u0 2) (%cdiv gz bz))
                                 (u8-put-u32-le! ftape off +dev-disp-indirect+)
                                 (u8-put-u32-le! ftape (fx+ off 32) h-alive)
                                 (u8-put-u32-le! ftape (fx+ off 36) (fx* ind-i 12))
                                 (set! ind-i (fx+ ind-i 1))))
                              (else
                               (set! ig-ok? #f))))))))
                (do ((r 2 (fx+ r 1))) ((or (not ig-ok?) (fx>= r fnd)))
                  (let* ((off  (fx* r +dev-disp-bytes+))
                         (kind (u8-ref-u32-le ftape off))
                         (pso  (u8-ref-u32-le ftape (fx+ off 4))))
                    (cond
                      ((or (fx= kind +gpu-disp-barrier+) (fx= kind +dev-disp-use-weights+))
                       (void))
                      (use-cmp?
                       (cond
                         ((fx= pso p-plan)
                          (when in-g? (conv! r))
                          (when ig-ok?
                            (unless in-g? (set! first-g-rec (fx+ r 1)))
                            (set! p-ents (cons (vector off (fx* ind-i 3) -1) p-ents))
                            (set! in-g? #t)))
                         (in-g?
                          (when (and (pair? p-ents)
                                     (fx< (vector-ref (car p-ents) 2) 0)
                                     (%pso-in-s32v? pso p-guc-v))
                            (vector-set! (car p-ents) 2 (fx* ind-i 3)))
                          (conv! r))))
                      (else
                       (cond
                         ((fx= pso p-ag)
                          (when in-g? (conv! r))
                          (when ig-ok?
                            (unless in-g? (set! first-g-rec (fx+ r 1)))
                            (set! g-offs (cons (cons off (fx* ind-i 3)) g-offs))
                            (set! in-g? #t)))
                         (in-g?
                          (conv! r)))))))
                ;; Reject if any dynamic pos0/pos0+1 patch targets grid dims (< 176) of an indirect record
                (let ((chk-p (lambda (pv)
                               (do ((j 0 (fx+ j 1))) ((or (not ig-ok?) (fx>= j (u32vector-length pv))))
                                 (let* ((po (u32vector-ref pv j))
                                        (ri (fxarithmetic-shift-right po 8)))
                                   (when (and (fx>= ri first-g-rec) (fx< (fxand po 255) 176))
                                     (set! ig-ok? #f)))))))
                  (chk-p fp0) (chk-p fp1))
                (when (and ig-ok? use-cmp?)
                  (let ((tot-u32 (fx* ind-i 3)))
                    (when (or (fx<= tot-u32 0) (fx>= tot-u32 65536))
                      (set! ig-ok? #f))
                    (for-each
                      (lambda (pe)
                        (when (fx< (vector-ref pe 2) 0) (set! ig-ok? #f)))
                      p-ents)))))
            (if (and use-ig? (not ig-ok?))
              ;; Fail-closed fallback: assemble proven `svx` serial tape
              (%assemble-sb-core! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b #f
                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)
              (let* ((tot-u32 (if ig-ok? (fx* ind-i 3) 0))
                     (trim-u32 (if (and ig-ok? (fx> tot-u32 0))
                                 (let ((v (make-u32vector tot-u32 0)))
                                   (do ((j 0 (fx+ j 1))) ((fx>= j tot-u32) v)
                                     (u32vector-set! v j (u32vector-ref src-u32 j))))
                                 #f)))
                (when (and ig-ok? (fx> tot-u32 0))
                  (u8-put-u32-le! ftape (fx+ +dev-disp-bytes+ 176) tot-u32)
                  (if use-cmp?
                    (for-each
                      (lambda (pe)
                        (let ((boff   (vector-ref pe 0))
                              (st-u32 (vector-ref pe 1))
                              (gu-u32 (vector-ref pe 2)))
                          (u8-put-u32-le! ftape (fx+ boff 184) gu-u32)
                          (u8-put-u32-le! ftape (fx+ boff 188)
                            (fxior (fxand st-u32 #xFFFF) (fxarithmetic-shift-left tot-u32 16)))))
                      p-ents)
                    (for-each
                      (lambda (pr)
                        (u8-put-u32-le! ftape (fx+ (car pr) 176) (cdr pr))
                        (u8-put-u32-le! ftape (fx+ (car pr) 180) tot-u32))
                      g-offs)))
                (values ok-g? ftape fnd fp0 fp1 ok-tpl? fsd ffl use-gg? trim-u32 conc-used? (and ig-ok? use-cmp?))))))))))

(def (%assemble-sb!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum) (root-b : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (%assemble-sb-core! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b #t
    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))

;; In-Place Floor/KMin Tape Patching:
;; Patches `fl-root-q16`, `fl-spec-q16`, and `kmin` bits `8..15` directly in the cached
;; superblock tape (`< 1 us`, ZERO `sb-cache` misses when live entropy switches strata!).
(def (%patch-sb-floors! (u : :u8vector) (fl-v : :u32vector) (use-gg? : :boolean)
                        (K : :fixnum) (sl-len : :fixnum)
                        (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)) => :void
  (let ((n    (u32vector-length fl-v))
        (kmin (fxmax 1 (fxmin K kmin-root))))
    (if use-gg?
      (let ((sl-bit (if (and (fx> sl-len 0) (fx< fl-root-q16 52429)) 1 0)))
        (do ((j 0 (fx+ j 1))) ((fx>= j n))
          (let* ((boff (u32vector-ref fl-v j))
                 (old  (u8-ref-u32-le u (fx+ boff 200)))
                 (nmpk (fxior (fxand old #xFFFF00FE)
                              (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) sl-bit))))
            (u8-put-u32-le! u (fx+ boff 196) fl-root-q16)
            (u8-put-u32-le! u (fx+ boff 200) nmpk))))
      (do ((j 0 (fx+ j 1))) ((fx>= j n))
        (let* ((boff (u32vector-ref fl-v j))
               (old  (u8-ref-u32-le u (fx+ boff 200)))
               (nmpk (fxior (fxand old #xFFFF00FF)
                            (fxarithmetic-shift-left (fxand kmin 255) 8))))
          (u8-put-u32-le! u (fx+ boff 192) fl-root-q16)
          (u8-put-u32-le! u (fx+ boff 196) fl-spec-q16)
          (u8-put-u32-le! u (fx+ boff 200) nmpk))))))

;; Dynamic hook bound by `pre-wired-expert-slab-driver` for Single-CB In-Place `Plan(m)`
;; miss-resume staging: `(stager miss-li B root-b fl-root fl-spec kmin-r) => :boolean`.
(def current-split-ind-plan-resume-stager (make-parameter #f))

;; Pure Lean-bound strictly monotone `mg_moe_split_ind_plan` admission floor
;; (`monotonePlanAdmitFloor` in `CoupledRateDistortionPhaseTransitionLaw.lean`).
(def (split-ind-plan-admit-floor (is-root? : :boolean) (fl : :fixnum)) => :fixnum
  (cond
    ((fx>= fl 52429) fl)
    (is-root?        fl)
    (else            (fxarithmetic-shift-right fl 1))))

;; Pure Lean-bound bit-exact `mg_moe_split_ind_plan` row admission predicate
;; (`monotonePlanRowAdmitted` in `CoupledRateDistortionPhaseTransitionLaw.lean`).
(def (split-ind-plan-row-admitted?
       (is-root? : :boolean) (fl : :fixnum) (k-min : :fixnum)
       (top1-res? : :boolean) (res-k : :fixnum)
       (tot-w : :flonum) (res-w : :flonum)) => :boolean
  (if (fx>= fl 65536)
    (and (fl> tot-w 0.0) (fl>= res-w (fl* tot-w 0.999999)))
    (let* ((fl-admit (split-ind-plan-admit-floor is-root? fl))
           (k-admit  (if is-root? k-min (if (fx>= fl 52429) k-min 1)))
           (k-no-t1  (fxmax k-admit 3))
           (t1-ok?   (if is-root? top1-res? #t))
           (no-t1-fl (fxmin 39322 (fx+ fl 3277)))
           (bkl-mass (and (fx< fl 42598) (fx>= res-k k-no-t1) (fx> res-k 0) (fl> tot-w 0.0)
                          (fl>= (fl* res-w 65536.0) (fl* tot-w (exact->inexact no-t1-fl))))))
      (or (and (not is-root?) (fx< fl 52429) (fx>= res-k 1))
          bkl-mass
          (and t1-ok? (fx>= res-k k-admit) (fx> res-k 0) (fl> tot-w 0.0)
               (fl>= (fl* res-w 65536.0) (fl* tot-w (exact->inexact fl-admit))))))))

;; Pure Lean-bound Single-CB In-Place `Plan(m)` Miss-Resume guard (`inPlaceResumeAdmissible`).
(def (split-ind-plan-resume-admissible?
       (ig-used? : :boolean) (cmp-used? : :boolean) (conc-used? : :boolean)
       (mk : :fixnum) (last-resumed : :fixnum)
       (plan-rec : :fixnum) (nA : :fixnum)
       (need-non-t1 : :fixnum) (stage-cap : :fixnum)) => :boolean
  (and ig-used? cmp-used? (not conc-used?)
       (not (fx= mk last-resumed))
       (fx>= plan-rec 2) (fx< plan-rec nA)
       (fx> need-non-t1 0) (fx<= need-non-t1 stage-cap)))

;; Select the minimal deduped list of non-resident experts required across rows `0 .. B-1`
;; so `mg_moe_split_ind_plan` admits layer `m` with `miss_flag = 0` on in-place resume.
;; Accounts for BOTH Tier-1 (`e2s`) AND already-bound Tier-2 ring slots (`t2-rlayer`/`t2-reid`),
;; matching GPU `e2addr[li][e] != 0` 1-to-1 and avoiding redundant re-staging (`CRD-ATK-3`).
(def (split-ind-plan-select-non-t1
       (B : :fixnum) (K : :fixnum) (E : :fixnum) (root-b : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (k-min : :fixnum)
       (ids : :u32vector) (ws : :f32vector) (e2s : :s32vector)
       (t2-rlayer #f) (t2-reid #f) (layer-idx : :fixnum := -1)) => :list
  (let* ((e2s-len (s32vector-length e2s))
         (in-t2   (make-u8vector (fxmax 1 E) 0))
         (picked  (make-u8vector (fxmax 1 E) 0))
         (acc     '()))
    (when (and (s32vector? t2-rlayer) (s32vector? t2-reid) (fx>= layer-idx 0))
      (let* ((rl (:- t2-rlayer :s32vector))
             (re (:- t2-reid :s32vector))
             (sc (fxmin (s32vector-length rl) (s32vector-length re))))
        (do ((s 0 (fx+ s 1))) ((fx>= s sc))
          (when (fx= (s32vector-ref rl s) layer-idx)
            (let ((eid (s32vector-ref re s)))
              (when (and (fx>= eid 0) (fx< eid E))
                (u8vector-set! in-t2 eid 1)))))))
    (let ((is-res? (lambda (e)
                     (and (fx>= e 0) (fx< e E)
                          (or (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0))
                              (not (fx= (u8vector-ref in-t2 e) 0))))))
          (add!    (lambda (e)
                     (when (and (fx>= e 0) (fx< e E)
                                (not (and (fx< e e2s-len) (fx>= (s32vector-ref e2s e) 0)))
                                (fx= (u8vector-ref in-t2 e) 0)
                                (fx= (u8vector-ref picked e) 0))
                       (u8vector-set! picked e 1)
                       (set! acc (cons e acc))))))
      (do ((b 0 (fx+ b 1))) ((fx>= b B) (reverse acc))
        (let* ((base     (fx* b K))
               (is-root? (fx= b root-b))
               (fl       (if is-root? fl-root fl-spec))
               (tot-w    0.0) (res-w 0.0) (res-k 0)
               (t1-e     -1) (t1-w -1.0) (t1-res? #f))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let ((w (f32vector-ref ws (fx+ base k))))
              (when (and (flfinite? w) (fl> w 0.0))
                (let* ((e (u32vector-ref ids (fx+ base k)))
                       (r? (and (fx>= e 0) (fx< e E) (or (is-res? e) (not (fx= (u8vector-ref picked e) 0))))))
                  (set! tot-w (fl+ tot-w w))
                  (when (fl> w t1-w) (set! t1-w w) (set! t1-e e) (set! t1-res? r?))
                  (when r? (set! res-k (fx+ res-k 1)) (set! res-w (fl+ res-w w)))))))
          (cond
            ((fx>= fl 65536)
             (do ((k 0 (fx+ k 1))) ((fx>= k K))
               (let ((w (f32vector-ref ws (fx+ base k))))
                 (when (and (flfinite? w) (fl> w 0.0))
                   (add! (u32vector-ref ids (fx+ base k)))))))
            ((not (split-ind-plan-row-admitted? is-root? fl k-min t1-res? res-k tot-w res-w))
             (when (and is-root? (not t1-res?) (fx>= t1-e 0) (fx< t1-e E))
               (add! t1-e)
               (set! t1-res? #t)
               (set! res-k (fx+ res-k 1))
               (set! res-w (fl+ res-w t1-w)))
             (let lp ()
               (unless (split-ind-plan-row-admitted? is-root? fl k-min t1-res? res-k tot-w res-w)
                 (let ((be -1) (bw -1.0))
                   (do ((k 0 (fx+ k 1))) ((fx>= k K))
                     (let ((w (f32vector-ref ws (fx+ base k))))
                       (when (and (flfinite? w) (fl> w bw))
                         (let ((e (u32vector-ref ids (fx+ base k))))
                           (when (and (fx>= e 0) (fx< e E)
                                      (not (is-res? e))
                                      (fx= (u8vector-ref picked e) 0))
                             (set! bw w) (set! be e))))))
                   (when (fx>= be 0)
                     (add! be)
                     (set! res-k (fx+ res-k 1))
                     (set! res-w (fl+ res-w bw))
                     (lp))))))))))))

;; Pure Lean-bound O(1) suffix-slice dispatch count (`split_ind_suffix_slice_bounds_sound`).
(def (split-ind-suffix-slice-nd (sd : :fixnum) (nA : :fixnum)) => :fixnum
  (if (and (fx>= sd 1) (fx< sd nA)) (fx+ 1 (fx- nA sd)) 0))

;; Pure Lean-bound full-40-layer 1-CB batch gate (`split_ind_full_1cb_batch_residency_gated`):
;; admits full `blk-sz = m` on `B > 1` only when residency `>= 75%` or pool proved `consec-clean >= 1`.
(def (split-ind-full-1cb-batch-admissible?
       (B : :fixnum) (res-floor-q16 : :fixnum) (cap : :fixnum) (E : :fixnum) (consec-clean : :fixnum)) => :boolean
  (and (fx> B 1) (fx< res-floor-q16 65536)
       (or (and (fx> E 0) (fx>= (fx* (fxmax 0 cap) 100) (fx* E 75)))
           (fx>= consec-clean 1))))

(def (%run-superblock!
       (tbl : expert-slab-split-ind-table) prog (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure) (tail-tape-pair #f) (slice-ctx #f) (resume-rec-opt #f))
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ws ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1))
         (sl-len (graph-tape-encoder-shortlist-len enc))
         (root-b (split-ind-root-row B gdn-ro sl-len)))
    (if (and (expert-slab-split-ind-table-has-recurrent? tbl) (fx> B 1) (fx= gdn-ro 0)
             (not (expert-slab-split-ind-table-gated-batch-rec-ready? tbl)))
      (values -2 #f #f #f)
      (let* ((mf-id  (expert-slab-split-ind-table-miss-flag-buf tbl))
             (ext-nd (if (pair? tail-tape-pair) (cdr tail-tape-pair) 0))
             (sl-ok? (and (vector? slice-ctx) (fx>= s (vector-ref slice-ctx 0))
                          (fx< (fx- s (vector-ref slice-ctx 0)) (s32vector-length (vector-ref slice-ctx 3)))))
             (sl-sd  (cond
                       ((and sl-ok? (fixnum? resume-rec-opt) (fx>= resume-rec-opt 2)
                             (fx< resume-rec-opt (vector-ref slice-ctx 2)))
                        resume-rec-opt)
                       (sl-ok?
                        (s32vector-ref (vector-ref slice-ctx 3) (fx- s (vector-ref slice-ctx 0))))
                       (else 0)))
             (sl-nd1 (if sl-ok? (split-ind-suffix-slice-nd sl-sd (vector-ref slice-ctx 2)) 0)))
        (if (fx> sl-nd1 0)
          (let* ((uA     (:- (vector-ref slice-ctx 1) :u8vector))
                 (nA     (:- (vector-ref slice-ctx 2) :fixnum))
                 (ig-u32 (:- (vector-ref slice-ctx 4) :fixnum))
                 (conc?  (vector-ref slice-ctx 5))
                 (cmp?   (vector-ref slice-ctx 6))
                 (ig?    (fx> ig-u32 0))
                 ;; Concurrent suffix-slice barrier (`concurrent_suffix_resume_barrier_necessary_and_sufficient`):
                 ;; in `MTLDispatchTypeConcurrent`, emit `+gpu-disp-barrier+` immediately
                 ;; after `args_init` before resuming `uA[sl-sd .. nA)`.
                 (hdr    (cond ((and ig? conc?) 3) (ig? 2) (else 1)))
                 (sl-nd  (fx+ hdr (fx- nA sl-sd)))
                 (tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0))
                 (tbuf   (%ensure-tape! tbl (fx+ sl-nd tb-bar ext-nd 2))))
            (pack-gpu-dispatch-256b! tbuf 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
            (when conc? (tape-record-set-concurrent! tbuf 0 #t))
            (when ig?
              (pack-gpu-dispatch-256b! tbuf 1 +dev-disp-tg+ (expert-slab-split-ind-table-pso-args-init tbl) 1 1 1 256 1 1
                (list (list 0 (%h-dev (expert-slab-split-ind-table-args-src-buf tbl)))
                      (list 1 (%h-dev (expert-slab-split-ind-table-args-live-buf tbl))))
                (list (list 2 ig-u32)))
              (when conc?
                (tape-record-set-concurrent! tbuf 1 #t)
                (pack-gpu-barrier-256b! tbuf 2)))
            (subu8vector-move! uA (fx* sl-sd +dev-disp-bytes+) (fx* nA +dev-disp-bytes+) tbuf (fx* hdr +dev-disp-bytes+))
            (when (fx> tb-bar 0)
              (pack-gpu-barrier-256b! tbuf sl-nd))
            (when (fx> ext-nd 0)
              (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) tbuf (fx* (fx+ sl-nd tb-bar) +dev-disp-bytes+)))
            (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
            (let ((tk (gpu-prog-submit-tape! prog tbuf (fx+ sl-nd tb-bar ext-nd) 0)))
              (if (or (fx< tk 0) (not (fx= (gpu-prog-wait-ticket! prog tk) 0))) (values -1 slice-ctx ig? cmp?)
                (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                  (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) slice-ctx ig? cmp?)))))
          (let* ((comp?  (graph-tape-oopp-compacted? enc))
                 (m-len  (vector-length lvec))
                 (use-c? (split-ind-oopp-sb-cache-admissible? comp? s e m-len ext-nd))
                 (cm0    (graph-tape-encoder-cache-misses enc))
                 (rev    (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                              (object-state-revision (graph-tape-encoder-tape-state enc)))))
            (when (and use-c? (or (not (eq? enc (expert-slab-split-ind-table-sb-cache-enc tbl)))
                                  (not (fx= rev (expert-slab-split-ind-table-sb-cache-rev tbl)))))
              (hash-clear! (expert-slab-split-ind-table-sb-cache tbl))
              (set! (expert-slab-split-ind-table-sb-cache-enc tbl) enc)
              (set! (expert-slab-split-ind-table-sb-cache-rev tbl) rev))
            (let-values (((ok-g? tape base-nd sctx src-u32 conc? cmp?)
                          (if (not use-c?)
                            (let-values (((og u n _p0 _p1 _ok _sd _fl _ug su cc cm)
                                          (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                                            lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                            lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                              (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                  (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                              (values og u n #f su cc cm))
                            (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
                                   (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
                                   (tokb  (if (and (vector? rb) (fx> (vector-length rb) 0)) (vector-ref rb 0) -1))
                                   (planb (if (and (vector? rb) (fx> (vector-length rb) 1)) (vector-ref rb 1) -1))
                                   (lm-t  (if blk-lm? (fp-lmhead-row-offset B) 0))
                                   ;; `fl-root-q16`, `fl-spec-q16`, `kmin-root` patched in-place (`< 1 us`) — omitted from key!
                                   (key   (list s e B blk-lo blk-hi blk-lm? lm-t akb root-b save-r gdn-ro comp?
                                                (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                                                (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                                                tokb planb))
                                   (ht    (expert-slab-split-ind-table-sb-cache tbl))
                                   (ent   (hash-get ht key)))
                              (if ent
                                (let ((u (vector-ref ent 0)) (n (vector-ref ent 1)) (sdv (vector-ref ent 4))
                                      (su (vector-ref ent 7)) (cc (vector-ref ent 8)) (cm (vector-ref ent 9)))
                                  (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                                  (%patch-sb-floors! u (vector-ref ent 5) (vector-ref ent 6)
                                                     (expert-slab-split-ind-table-top-k tbl) sl-len
                                                     fl-root-q16 fl-spec-q16 kmin-root)
                                  (if (or (not comp?)
                                          (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
                                    (values #t u n (vector s u n sdv (if (u32vector? su) (u32vector-length su) 0) cc cm (vector-ref ent 5)) su cc cm)
                                    (let-values (((og u2 n2 _p0 _p1 _ok _sd _fl _ug su2 cc2 cm2)
                                                  (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                                                    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                                    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                                      (values og u2 n2 #f su2 cc2 cm2))))
                                (let-values (((og tA nA p0v p1v ok-tpl? sdv flv ugg? su cc cm)
                                              (%assemble-sb! tbl prog enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root root-b
                                                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                                lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                                  (if (and og ok-tpl?
                                           (or (not comp?)
                                               (graph-tape-patch-oopp-kv-pos! enc tA p0v p1v)))
                                    (let ((uA (make-u8vector (fx* (fx+ nA 32) +dev-disp-bytes+) 0)))
                                      (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
                                      (hash-put! ht key (vector uA nA p0v p1v sdv flv ugg? su cc cm))
                                      (when (split-ind-batch-cold-compile-observed? B og #t cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (set! (graph-tape-encoder-cache-misses enc)
                                        (fx+ (graph-tape-encoder-cache-misses enc) 1))
                                      (values #t uA nA (vector s uA nA sdv (if (u32vector? su) (u32vector-length su) 0) cc cm flv) su cc cm))
                                    (begin
                                      (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (values og tA nA #f su cc cm)))))))))
              (let ((ig-used? (and (u32vector? src-u32) (fx> (u32vector-length src-u32) 0))))
                (if (not ok-g?)
                  (values -2 #f #f #f)
                  (let* ((tb-bar (if (and (fx> ext-nd 0) conc? (dag-tape-concurrent? (car tail-tape-pair) ext-nd)) 1 0))
                         (tot-d  (fx+ base-nd tb-bar ext-nd))
                         (sub-u  (if (fx<= (fx* tot-d +dev-disp-bytes+) (u8vector-length tape))
                                   tape
                                   (let ((nb (%ensure-tape! tbl (fx+ tot-d 4))))
                                     (subu8vector-move! tape 0 (fx* base-nd +dev-disp-bytes+) nb 0)
                                     nb))))
                    (when ig-used?
                      (gpu-prog-write-u32! prog (expert-slab-split-ind-table-args-src-buf tbl)
                                           0 src-u32 (u32vector-length src-u32)))
                    (when (fx> tb-bar 0)
                      (pack-gpu-barrier-256b! sub-u base-nd))
                    (when (fx> ext-nd 0)
                      (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) sub-u (fx* (fx+ base-nd tb-bar) +dev-disp-bytes+)))
                    (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
                    (let ((tk (gpu-prog-submit-tape! prog sub-u tot-d 0)))
                      (if (fx< tk 0) (values -1 sctx ig-used? cmp?)
                        (let ((wrc (gpu-prog-wait-ticket! prog tk)))
                          (if (not (fx= wrc 0)) (values -1 sctx ig-used? cmp?)
                            (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                              (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) sctx ig-used? cmp?))))))))))))))))

(def (expert-slab-split-ind-batch-ready? tbl) => :boolean
  (and (expert-slab-split-ind-table? tbl)
       (let ((t (:- tbl expert-slab-split-ind-table)))
         (and (not (expert-slab-split-ind-table-closed? t))
              (expert-slab-split-ind-table-gated-rec-ready? t)
              (fx>= (expert-slab-split-ind-table-max-ind-b t) 2)))))

(def (expert-slab-split-ind-batch-1cb-hits tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-batch-1cb-hits (:- tbl expert-slab-split-ind-table)) :fixnum) 0))
(def (expert-slab-split-ind-batch-sb-compiles tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-batch-sb-compiles (:- tbl expert-slab-split-ind-table)) :fixnum) 0))
(def (expert-slab-split-ind-sb-misses tbl) => :fixnum
  (if (expert-slab-split-ind-table? tbl) (:- (expert-slab-split-ind-table-superblock-misses (:- tbl expert-slab-split-ind-table)) :fixnum) 0))

;; Pure Lean-bound Split-Ind recurrent-input completion flag (`split_ind_mark_recur_saved_enables_replay`):
;; marks `gpu-program-recur-inputs-saved?` iff the wave requested recurrent input capture (`save-recur-in?`)
;; AND Split-Ind completed the full op range (`op-end == n-ops`), enabling `gpu-prog-commit-wave-1cb!` replay.
(def (split-ind-mark-recur-saved-flag (save-recur-in? : :boolean) (op-end : :fixnum) (n-ops : :fixnum)) => :fixnum
  (if (and save-recur-in? (fx= op-end n-ops)) 1 0))

;; Recurrent-safe `B in 1..8` Single-CB Split-MoE executor with exact in-place miss recovery
;; (ZERO re-execution of `A_0 .. A_m`, ZERO GDN/PLE double-updates!).
(def (expert-slab-split-ind-try-submit!
       tbl prog (enc : graph-tape-encoder) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (res-floor-q16 : :fixnum) (live-hot : :fixnum) (live-h-mbits : :fixnum) (run-exact-subrange! : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure))
  (if (not (expert-slab-split-ind-table? tbl))
    #f
    (let* ((t     (:- tbl expert-slab-split-ind-table))
           (cap   (expert-slab-split-ind-table-cap-per-layer t))
           (E     (expert-slab-split-ind-table-n-experts t))
           (K     (expert-slab-split-ind-table-top-k t))
           (cd    (expert-slab-split-ind-table-cooldown-left t))
           (max-b (expert-slab-split-ind-table-max-ind-b t))
           (ck    (cond ((fx>= res-floor-q16 65536) 'zero-ulp-exact) ((fx>= res-floor-q16 52429) 'argmax-invariant) (else 'bounded-kl)))
           (fl-eff (bounded-kl-b1-effective-floor-q16 ck res-floor-q16))
           (h-ok?  (fx>= live-h-mbits 0))
           (fl-root (:- (.call SlabConvergencePolicy. admit-root-floor-q16 res-floor-q16 h-ok? live-h-mbits) :fixnum))
           (fl-spec (if (fx<= B 1)
                      fl-root
                      (:- (.call SlabConvergencePolicy. admit-spec-floor-q16 res-floor-q16 h-ok? live-h-mbits) :fixnum)))
           (kmin-r  (:- (.call SlabConvergencePolicy. admit-root-k-min K res-floor-q16 h-ok? live-h-mbits) :fixnum))
           (bkl-p (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct))))
           (ex-p  (:- (.@ SlabConvergencePolicy. exact-min-cap-pct) :fixnum))
           (gdn-ro (:- (gpu-program-wave-gdn-readonly? prog) :fixnum))
           (brec?  (expert-slab-split-ind-table-gated-batch-rec-ready? t))
           (sl-gg? (and (fx>= B 9)
                        (expert-slab-split-ind-table-gg-1cb-ready? t)
                        (fx> (graph-tape-encoder-shortlist-len enc) 0)
                        (fx< res-floor-q16 52429)))
           (eff-cd (if sl-gg? 0 cd))
           (eff-fl-root (if sl-gg? (fxmin fl-root res-floor-q16) fl-root))
           (std-ok? (and (live-recurrent-split-single-cb-batch-admissible?
                           (expert-slab-split-ind-table-closed? t)
                           (expert-slab-split-ind-table-has-recurrent? t)
                           #t (expert-slab-split-ind-table-gated-rec-ready? t)
                           B max-b cap E fl-eff eff-cd bkl-p ex-p)
                         (or (not (expert-slab-split-ind-table-has-recurrent? t))
                             (fx= B 1) (fx> gdn-ro 0) brec?)))
           (ckpt-mode-b?
             (and (not std-ok?)
                  (overram-linear-checkpointed-mode-b-admissible?
                    (expert-slab-split-ind-table-closed? t)
                    (expert-slab-split-ind-table-has-recurrent? t)
                    #t (expert-slab-split-ind-table-gated-rec-ready? t)
                    (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
                    B max-b gdn-ro
                    cap E K live-hot eff-cd bkl-p 50 brec?))))
      (cond
        ((and (fx> cd 0) (not sl-gg?))
         (set! (expert-slab-split-ind-table-cooldown-left t) (fx- cd 1)) #f)
        ((and (fx>= B 9) (not sl-gg?))
         #f)
        ((not (or std-ok? ckpt-mode-b?))
         #f)
        (else
         (case (.call SlabConvergencePolicy. entropy-stratum res-floor-q16 h-ok? live-h-mbits)
           ((ultra-calm) (set! (expert-slab-split-ind-table-ultra-calm-waves t) (fx+ (expert-slab-split-ind-table-ultra-calm-waves t) 1)))
           ((calm)       (set! (expert-slab-split-ind-table-calm-waves t) (fx+ (expert-slab-split-ind-table-calm-waves t) 1)))
           (else         (set! (expert-slab-split-ind-table-active-waves t) (fx+ (expert-slab-split-ind-table-active-waves t) 1))))
         (let* ((m       (vector-length lvec))
                (entries (expert-slab-split-ind-table-moe-entry-ops t))
                (ends    (expert-slab-split-ind-table-layer-end-ops t))
                (b-res   (expert-slab-split-ind-table-b-res t))
                (sres    (expert-slab-split-ind-table-save-res-buf t))
                (rb      (expert-slab-split-ind-table-res-bytes t))
                (b-rb    (fx* B rb))
                (l-str   (fx* max-b rb))
                ;; Hardware-Indirect Zero-Waste Single-Encoder Superblock:
                ;; When `ind-gate-ready?` is `#t` (`B <= 8`), full `blk-sz = m` (`40` layers in 1
                ;; continuous compute encoder!) has ZERO post-miss dense waste, ZERO `svx` blit
                ;; switches, and 100% direct miss recovery across all layers `0..m-1`!
                (ig-avail? (and (not sl-gg?) (expert-slab-split-ind-table-ind-gate-ready? t) (fx<= B 8)))
                (cc-hyst (let ((cc (expert-slab-split-ind-table-consec-clean t)))
                           (if (fx>= cc 3) cc 0)))
                (full?   (or ig-avail?
                             sl-gg?
                             (split-ind-full-1cb-batch-admissible? B res-floor-q16 cap E cc-hyst)
                             (live-single-cb-mode-a-cert-admissible?
                               1 cap E fl-eff (fx>= m 8) (expert-slab-split-ind-table-consec-clean t) 3 bkl-p ex-p)))
                (blk-sz  (if full? m (ect-moe-mode-b-adaptive-span cap E (expert-slab-split-ind-table-roi-score t) m)))
                (raw-mm  (ics-bkl-mode-b-max-layer-misses m cap E fl-eff (wave-gov-single-cb-max-layer-misses m cap E)))
                (max-mm  (ect-moe-split-ind-max-layer-misses m raw-mm))
                (tb      (and (fx>= B 1) (fx<= B 4) (current-fused-lmhead-tail-tape)))
                (tpair   (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
                (blocks
                  (let blp ((s 0) (lo op-start) (acc '()))
                    (if (fx>= s m)
                      (reverse acc)
                      (let* ((e     (fxmin (fx- m 1) (fx- (fx+ s blk-sz) 1)))
                             (last? (fx= e (fx- m 1)))
                             (hi    (if last? op-end (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec e)) :fixnum)))))
                        (blp (if (fx= hi op-end) m (fx+ e 1)) hi
                             (cons (vector s (if (fx= hi op-end) (fx- m 1) e) lo hi (and (fx= hi op-end) lm?) #f #f) acc)))))))
            (let hlp ((hs blocks) (hits-n 0) (misses-n 0) (bailed? #f) (last-res-mk -1))
              (if (null? hs)
                (begin
                  (unless bailed?
                    (let-values (((nroi ncd) (ect-moe-mode-b-token-roi-step (expert-slab-split-ind-table-roi-score t) m hits-n misses-n 0)))
                      (set! (expert-slab-split-ind-table-roi-score t) nroi)
                      (let ((ecd (split-ind-wave-end-cooldown hits-n ncd)))
                        (when (fx> ecd 0) (set! (expert-slab-split-ind-table-cooldown-left t) ecd)))))
                  (when (and full? (fx= misses-n 0))
                    (if (fx= B 1)
                      (set! (expert-slab-split-ind-table-fast-1cb-hits t) (fx+ (expert-slab-split-ind-table-fast-1cb-hits t) 1))
                      (set! (expert-slab-split-ind-table-batch-1cb-hits t) (fx+ (expert-slab-split-ind-table-batch-1cb-hits t) 1))))
                  (set! (expert-slab-split-ind-table-consec-clean t)
                        (split-ind-next-consec-clean (expert-slab-split-ind-table-consec-clean t) bailed? misses-n))
                  (gpu-prog-submit-tape! prog (expert-slab-split-ind-table-tape-u8 t) 0
                    (split-ind-mark-recur-saved-flag
                      (and (gpu-program-wave-save-recur-in? prog) #t)
                      op-end (graph-tape-encoder-n-ops enc))))
                (let* ((h      (car hs))
                       (s      (vector-ref h 0)) (e (vector-ref h 1))
                       (lo     (vector-ref h 2)) (hi (vector-ref h 3)) (hlm? (vector-ref h 4)) (sctx0 (vector-ref h 5))
                       (rrec0  (vector-ref h 6))
                       ;; Defer fused LM-head tail on early Over-RAM `s < m - 8` unless clean streak >= 1
                       (ht-ok? (or (not ig-avail?)
                                   (fx>= (fx* (fxmax 0 cap) 100) (fx* E 75))
                                   (fx>= (expert-slab-split-ind-table-consec-clean t) 1)
                                   (fx>= s (fx- m 8))))
                       (htpair (and ht-ok? (null? (cdr hs)) tpair (not (vector-ref tb 2)) tpair)))
                  (let-values (((mf sctx1 ig-used? cmp-used?)
                                (%run-superblock!
                                  t prog enc lvec s e B lo hi pos0 hlm? akb eff-fl-root fl-spec kmin-r
                                  lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                  lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn htpair sctx0 rrec0)))
                    (when (and ig-used? (fx= s 0) (not rrec0))
                      (set! (expert-slab-split-ind-table-ind-gate-waves t)
                        (fx+ (expert-slab-split-ind-table-ind-gate-waves t) 1)))
                    (when (and cmp-used? (fx= s 0) (not rrec0))
                      (set! (expert-slab-split-ind-table-compact-plan-waves t)
                        (fx+ (expert-slab-split-ind-table-compact-plan-waves t) 1)))
                    (cond
                      ((fx= mf -2)
                       ;; Aborted BEFORE GPU submission -> safe to decline to exact path!
                       (if (and (fx= lo op-start) (fx= misses-n 0)) #f
                         (let ((etk (run-exact-subrange! lo op-end (if lm? 1 0))))
                           (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) -1 (hlp '() hits-n (fx+ misses-n 1) #t last-res-mk)))))
                      ((fx= mf 0)
                       (when htpair (vector-set! tb 2 #t))
                       (set! (expert-slab-split-ind-table-superblock-hits t) (fx+ (expert-slab-split-ind-table-superblock-hits t) 1))
                       (hlp (cdr hs) (fx+ hits-n 1) misses-n bailed? last-res-mk))
                      (else
                       ;; Exact post-`A_m` in-place recovery or Single-CB In-Place `Plan(m)` Suffix-Resume!
                       (let* ((nm      (fx+ misses-n 1))
                              (miss-li (if (fx> mf 0) (fx- mf 1) -1))
                              (mk      (let flp ((k s))
                                         (cond ((fx> k e) -1)
                                               ((fx= (:- (lay-idx-fn (vector-ref lvec k)) :fixnum) miss-li) k)
                                               (else (flp (fx+ k 1)))))))
                         (let-values (((nroi ncd _rx) (single-cb-mode-b-block-outcome mf (expert-slab-split-ind-table-roi-score t))))
                           (set! (expert-slab-split-ind-table-roi-score t) nroi)
                           (when (fx< mf 0) (set! (expert-slab-split-ind-table-cooldown-left t) (fxmax 1 ncd)))
                           (set! (expert-slab-split-ind-table-superblock-misses t) (fx+ (expert-slab-split-ind-table-superblock-misses t) 1))
                           (set! (expert-slab-split-ind-table-in-place-recoveries t) (fx+ (expert-slab-split-ind-table-in-place-recoveries t) 1))
                           (when (fx>= miss-li 0) (set! (expert-slab-split-ind-table-last-miss-layer t) miss-li))
                           (if (not (and (fx>= mk s) (fx<= mk e)))
                             -1
                             (let* ((m-lo    (s32vector-ref entries miss-li))
                                    (m-hi    (if (fx= mk e) hi (s32vector-ref ends miss-li)))
                                    (stager  (current-split-ind-plan-resume-stager))
                                    (flv     (and (vector? sctx1) (fx>= (vector-length sctx1) 8) (vector-ref sctx1 7)))
                                    (s0      (if (vector? sctx1) (:- (vector-ref sctx1 0) :fixnum) s))
                                    (nA      (if (vector? sctx1) (:- (vector-ref sctx1 2) :fixnum) 0))
                                    (conc1?  (and (vector? sctx1) (vector-ref sctx1 5)))
                                    (pi      (fx- mk s0))
                                    (prec    (if (and (u32vector? flv) (fx>= pi 0) (fx< pi (u32vector-length flv)))
                                               (fxarithmetic-shift-right (u32vector-ref flv pi) 8)
                                               -1))
                                    (root-b  (split-ind-root-row B gdn-ro (graph-tape-encoder-shortlist-len enc)))
                                    ;; Single-CB In-Place `Plan(mk)` Suffix-Resume (`InPlacePlanMissResumeLaw.lean`):
                                    ;; Stages missing experts into Tier-1/Tier-2 (`e2addr`) and immediately resumes
                                    ;; `uA[prec .. nA)` in ONE CB (`M+1` vs `2M+1` CBs, 0 recurrent double-updates,
                                    ;; single-shot `mk != last-res-mk` fail-closed termination).
                                    (resumed?
                                      (and (procedure? stager)
                                           ig-used? cmp-used? (not conc1?)
                                           (not (fx= mk last-res-mk))
                                           (fx>= prec 2) (fx< prec nA)
                                           (not (split-ind-rate-gated-bailout? nm mk m max-mm))
                                           (and (stager miss-li B root-b eff-fl-root fl-spec kmin-r) #t))))
                               (if resumed?
                                 (begin
                                   (set! (expert-slab-split-ind-table-in-place-plan-resumes t)
                                     (fx+ (expert-slab-split-ind-table-in-place-plan-resumes t) 1))
                                   (hlp (cons (vector mk e m-lo hi hlm? sctx1 prec) (cdr hs)) hits-n nm bailed? mk))
                                 (let ((direct? (or ig-used? (and (fx= mk e) (not hlm?)))))
                                   (unless ig-used?
                                     (gpu-prog-copy-buf! prog sres (fx* miss-li l-str) prog b-res 0 b-rb))
                                   (let ((etk (run-exact-subrange! m-lo m-hi (if (and (fx= m-hi hi) hlm?) 1 0) direct?)))
                                     (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0)))
                                       -1
                                       (begin
                                         (cond
                                           ((and (fx= m-hi op-end) (null? (cdr hs)))
                                            (hlp '() hits-n nm bailed? last-res-mk))
                                           ((split-ind-rate-gated-bailout? nm mk m max-mm)
                                            (set! (expert-slab-split-ind-table-cooldown-left t) (split-ind-bailout-cooldown hits-n))
                                            (let ((ttk (run-exact-subrange! m-hi op-end (if lm? 1 0))))
                                              (if (or (fx< ttk 0) (not (fx= (gpu-prog-wait-ticket! prog ttk) 0))) -1 (hlp '() hits-n nm #t last-res-mk))))
                                           ((and (fx< mk e) (fx< m-hi hi))
                                            (hlp (cons (vector (fx+ mk 1) e m-hi hi hlm? sctx1 #f) (cdr hs)) hits-n nm bailed? last-res-mk))
                                           (else
                                            (hlp (cdr hs) hits-n nm bailed? last-res-mk))))))))))))))))))))))))

(def (expert-slab-split-ind-try-submit-b1!
       tbl prog enc lvec op-start op-end pos0 lm? akb res-floor-q16 live-hot live-h-mbits run-exact-subrange! . fns)
  (apply expert-slab-split-ind-try-submit!
         tbl prog enc lvec 1 op-start op-end pos0 lm? akb res-floor-q16 live-hot live-h-mbits run-exact-subrange! fns))

(def (expert-slab-split-ind-close! tbl prog) => :void
  (when (and (expert-slab-split-ind-table? tbl) (not (expert-slab-split-ind-table-closed? tbl)))
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (set! (expert-slab-split-ind-table-closed? t) #t)
      (when prog
        (let ((nl    (expert-slab-split-ind-table-n-layers t))
              (gbufs (expert-slab-split-ind-table-e2addr-g-bufs t))
              (ubufs (expert-slab-split-ind-table-e2addr-u-bufs t))
              (dbufs (expert-slab-split-ind-table-e2addr-d-bufs t))
              (wbufs (expert-slab-split-ind-table-eff-w-bufs t)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (when (fx>= (s32vector-ref gbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref gbufs l)) (s32vector-set! gbufs l -1))
            (when (fx>= (s32vector-ref ubufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref ubufs l)) (s32vector-set! ubufs l -1))
            (when (fx>= (s32vector-ref dbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref dbufs l)) (s32vector-set! dbufs l -1))
            (when (fx>= (s32vector-ref wbufs l) 0) (gpu-prog-free-buf! prog (s32vector-ref wbufs l)) (s32vector-set! wbufs l -1)))
          (when (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-save-res-buf t))
            (set! (expert-slab-split-ind-table-save-res-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-miss-flag-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-miss-flag-buf t))
            (set! (expert-slab-split-ind-table-miss-flag-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-gg-bk-valid-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-gg-bk-valid-buf t))
            (set! (expert-slab-split-ind-table-gg-bk-valid-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-gg-wsrc-t1-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-gg-wsrc-t1-buf t))
            (set! (expert-slab-split-ind-table-gg-wsrc-t1-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-args-src-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-args-src-buf t))
            (set! (expert-slab-split-ind-table-args-src-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-args-live-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-args-live-buf t))
            (set! (expert-slab-split-ind-table-args-live-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-kept-bk-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-kept-bk-buf t))
            (set! (expert-slab-split-ind-table-kept-bk-buf t) -1))
          (when (fx>= (expert-slab-split-ind-table-row-kept-buf t) 0)
            (gpu-prog-free-buf! prog (expert-slab-split-ind-table-row-kept-buf t))
            (set! (expert-slab-split-ind-table-row-kept-buf t) -1))))))
  (void))

(def (expert-slab-split-ind-stats tbl) => :list
  (if (not (expert-slab-split-ind-table? tbl))
    '()
    (let ((t (:- tbl expert-slab-split-ind-table)))
      (list (cons 'split-ind-1cb-hits      (expert-slab-split-ind-table-fast-1cb-hits t))
            (cons 'split-ind-batch-1cb-hits (expert-slab-split-ind-table-batch-1cb-hits t))
            (cons 'split-ind-batch-sb-compiles (expert-slab-split-ind-table-batch-sb-compiles t))
            (cons 'split-ind-sb-hits       (expert-slab-split-ind-table-superblock-hits t))
            (cons 'split-ind-sb-misses     (expert-slab-split-ind-table-superblock-misses t))
            (cons 'split-ind-recoveries    (expert-slab-split-ind-table-in-place-recoveries t))
            (cons 'split-ind-last-miss-lay (expert-slab-split-ind-table-last-miss-layer t))
            (cons 'split-ind-t2-binds      (expert-slab-split-ind-table-t2-binds t))
            (cons 'split-ind-t2-evicts     (expert-slab-split-ind-table-t2-evicts t))
            (cons 'split-ind-ultra-calm-waves (expert-slab-split-ind-table-ultra-calm-waves t))
            (cons 'split-ind-calm-waves    (expert-slab-split-ind-table-calm-waves t))
            (cons 'split-ind-active-waves  (expert-slab-split-ind-table-active-waves t))
            (cons 'split-ind-ind-gate-waves (expert-slab-split-ind-table-ind-gate-waves t))
            (cons 'split-ind-compact-plan-waves (expert-slab-split-ind-table-compact-plan-waves t))
            (cons 'split-ind-plan-resumes  (expert-slab-split-ind-table-in-place-plan-resumes t))
            (cons 'split-ind-conc-dag-tapes (expert-slab-split-ind-table-conc-dag-tapes t))
            (cons 'split-ind-conc-dag-bars-saved (expert-slab-split-ind-table-conc-dag-bars-saved t))))))
