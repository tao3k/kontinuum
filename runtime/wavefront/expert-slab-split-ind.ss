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
                 pack-gpu-dispatch-256b! u8-ref-u32-le u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 bounded-kl-b1-effective-floor-q16 bounded-kl-effective-k-min
                 single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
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
  expert-slab-split-ind-sync-unbind!
  expert-slab-split-ind-sync-bind!
  expert-slab-split-ind-try-submit!
  expert-slab-split-ind-try-submit-b1!
  expert-slab-split-ind-batch-ready?
  expert-slab-split-ind-batch-1cb-hits expert-slab-split-ind-batch-sb-compiles expert-slab-split-ind-sb-misses
  split-ind-mark-recur-saved-flag
  split-ind-full-1cb-batch-admissible?
  split-ind-suffix-slice-nd
  expert-slab-split-ind-close!
  expert-slab-split-ind-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +split-ind-max-batch+ 8)

(defstruct expert-slab-split-ind-table
  ((n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum) (cap-per-layer : :fixnum)
   (has-recurrent? : :boolean) (gated-rec-ready? : :boolean)
   (b-res : :fixnum) (res-bytes : :fixnum) (max-ind-b : :fixnum) (save-res-buf : :fixnum)
   (moe-entry-ops : :s32vector) (layer-end-ops : :s32vector)
   (pso-gu-ind-v : :s32vector) (pso-dn-ind-v : :s32vector)
   (pso-conv-orig : :fixnum) (pso-conv-gated : :fixnum)
   (pso-gdn-orig : :fixnum)  (pso-gdn-gated : :fixnum) (pso-gdn-fb : :fixnum)
   (pso-gdn-narrow : :fixnum) (pso-gdn-tree-narrow : :fixnum) (pso-gdn-c16 : :fixnum)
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

(def (expert-slab-split-ind-create!
       prog (nl : :fixnum) (E : :fixnum) (K : :fixnum) (cap : :fixnum)
       (lays : :vector) (lay-router-fn : :procedure) (lay-merge-fn : :procedure)
       (lay-gu-type-fn : :procedure) (lay-dn-type-fn : :procedure))
  (let-values (((pso-ok? p-gu-v p-dn-v)
                (if (and (fx> nl 0) (fx> E 0) (fx> K 0))
                  (%resolve-split-ind-psos prog nl lays lay-gu-type-fn lay-dn-type-fn)
                  (values #f (make-s32vector 0) (make-s32vector 0))))
               ((lay-ok? b-res res-bytes entries ends)
                (%discover-layout prog lays lay-router-fn lay-merge-fn)))
    (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
           (has-ple? (and (gpu-prog-has-ple? prog) #t))
           (p-co     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0) -1))
           (p-cg     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b_gated" -1 0 0 0 0) -1))
           (p-go     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1" -1 0 0 0 0) -1))
           (p-gg     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b1_gated" -1 0 0 0 0) -1))
           (p-gfb    (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_b" -1 0 0 0 0) -1))
           (p-gn     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_narrow_b" -1 0 0 0 0) -1))
           (p-gt     (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_tree_narrow_b" -1 0 0 0 0) -1))
           (p-gc16   (if has-rec? (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_c16_b" -1 0 0 0 0) -1))
           (p-po     (if has-ple? (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0) -1))
           (p-pg     (if has-ple? (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b_gated" -1 0 0 0 0) -1))
           (rec-ok?  (or (not has-rec?)
                         (and (fx>= p-co 0) (fx>= p-cg 0) (fx>= p-go 0) (fx>= p-gg 0)
                              (or (not has-ple?) (and (fx>= p-po 0) (fx>= p-pg 0)))))))
      (if (not (and pso-ok? lay-ok? rec-ok?))
        #f
        (let* ((gbufs (make-s32vector nl -1))
               (ubufs (make-s32vector nl -1))
               (dbufs (make-s32vector nl -1))
               (wbufs (make-s32vector nl -1))
               (seids (make-vector nl #f))
               (mflag (gpu-prog-alloc-raw-buf! prog 4 0))
               (sres8 (gpu-prog-alloc-raw-buf! prog (fx* nl (fx* +split-ind-max-batch+ res-bytes)) 0))
               (max-b (if (fx>= sres8 0) +split-ind-max-batch+ 1))
               (sres  (if (fx>= sres8 0) sres8 (gpu-prog-alloc-raw-buf! prog (fx* nl res-bytes) 0)))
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
            (make-expert-slab-split-ind-table
              nl E K cap has-rec? rec-ok? b-res res-bytes max-b sres entries ends
              p-gu-v p-dn-v p-co p-cg p-go p-gg p-gfb p-gn p-gt p-gc16 p-po p-pg
              gbufs ubufs dbufs wbufs seids mflag
              (make-u32vector 1 0) (make-u32vector 1 0)
              (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
              (make-hash-table) #f -1 0 0 0 0 0 0 0 8 0 -1 #f)))))))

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
        (s32vector-set! sev slot eid))))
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
          (p-gn   (expert-slab-split-ind-table-pso-gdn-narrow tbl))
          (p-gt   (expert-slab-split-ind-table-pso-gdn-tree-narrow tbl))
          (p-gc16 (expert-slab-split-ind-table-pso-gdn-c16 tbl))
          (p-po   (expert-slab-split-ind-table-pso-ple-orig tbl))
          (p-pg   (expert-slab-split-ind-table-pso-ple-gated tbl))
          (b1?    (fx= B 1))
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
              ((and (fx>= p-gc16 0) (fx= pso p-gc16)) #f) ;; fail-closed on mutating chunk-16 GDN!
              ((and (fx>= p-co 0) (fx= pso p-co))
               (and (or b1? (not (fx= (fxand (%rec-imm-u32 tape off 7 0) 1) 0)))
                    (append-mf! off p-cg 8)
                    (lp (fx+ r 1))))
              ((and (fx>= p-po 0) (fx= pso p-po))
               (and (append-mf! off p-pg 15) (lp (fx+ r 1))))
              ((and (fx>= p-go 0) (fx= pso p-go))
               (and b1? (append-mf! off p-gg 12) (lp (fx+ r 1))))
              ((and (fx>= p-gt 0) (fx= pso p-gt))
               (lp (fx+ r 1))) ;; `mg_gdn_recurrence_tree_narrow_b`: statically `const S_all` (0 writes)
              ((or (and (fx>= p-gn 0) (fx= pso p-gn))
                   (and (fx>= p-gfb 0) (fx= pso p-gfb)))
               ;; For `2 <= B <= 8`, strictly require `gate_act` bit 1 set (`write_s == false`)!
               (and (not b1?)
                    (fx<= B +split-ind-max-batch+)
                    (not (fx= (fxand (%rec-imm-u32 tape off 11 0) 2) 0))
                    (lp (fx+ r 1))))
              (else (lp (fx+ r 1))))))))))

;; Assemble `B in 1..8` superblock `[s .. e]` with post-`A_l` residual checkpoints
;; (`save-res[li * max-ind-b * rb .. + B*rb)`), gated/read-only recurrent PSOs,
;; and split indirect MoE dispatches.
(def (%assemble-sb!
       (tbl : expert-slab-split-ind-table) (enc : graph-tape-encoder)
       (lvec : :vector) (s : :fixnum) (e : :fixnum) (B : :fixnum)
       (blk-lo : :fixnum) (blk-hi : :fixnum) (pos0 : :fixnum) (blk-lm? : :boolean) (akb : :fixnum)
       (fl-root-q16 : :fixnum) (fl-spec-q16 : :fixnum) (kmin-root : :fixnum)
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
         (gbufs   (expert-slab-split-ind-table-e2addr-g-bufs tbl))
         (ubufs   (expert-slab-split-ind-table-e2addr-u-bufs tbl))
         (dbufs   (expert-slab-split-ind-table-e2addr-d-bufs tbl))
         (wbufs   (expert-slab-split-ind-table-eff-w-bufs tbl))
         (h-mf    (%h-dev (expert-slab-split-ind-table-miss-flag-buf tbl)))
         (h-res   (%h-dev (expert-slab-split-ind-table-b-res tbl)))
         (h-sres  (%h-dev (expert-slab-split-ind-table-save-res-buf tbl)))
         (rb      (expert-slab-split-ind-table-res-bytes tbl))
         (max-b   (expert-slab-split-ind-table-max-ind-b tbl))
         (b-rb    (fx* B rb))
         (l-str   (fx* max-b rb))
         (segs    '())
         (tot-nd  1))
    (let lp ((k 0) (cur-op blk-lo))
      (if (fx>= k cnt)
        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op blk-hi B pos0 blk-lm? akb)))
          (set! segs (cons (vector 'seg tu8 nd) segs)) (set! tot-nd (fx+ tot-nd nd)))
        (let* ((lay   (vector-ref lvec (fx+ s k)))
               (li    (:- (lay-idx-fn lay) :fixnum))
               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
               (mlo   (:- (lay-merge-lo-fn lay) :fixnum))
               (me    (s32vector-ref entries li)))
          (if (and (fx>= me cur-op) (fx< me gu-op))
            (begin
              (when (fx> me cur-op)
                (let-values (((u1 n1 _s1) (graph-tape-compile-or-patch-range! enc cur-op me B pos0 #f akb)))
                  (set! segs (cons (vector 'seg u1 n1) segs)) (set! tot-nd (fx+ tot-nd n1))))
              (set! segs (cons (vector 'svx li) segs)) (set! tot-nd (fx+ tot-nd 1))
              (let-values (((u2 n2 _s2) (graph-tape-compile-or-patch-range! enc me gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg u2 n2) segs)))
                (set! tot-nd (fx+ tot-nd (fx+ n2 2)))))
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
              (set! segs (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs)))
              (set! tot-nd (fx+ tot-nd (fx+ nd 2)))))
          (if (fx< (fx+ k 1) cnt)
            (let ((le (s32vector-ref ends li)))
              (if (and (fx> le mlo) (fx<= le blk-hi))
                (let-values (((u3 n3 _s3) (graph-tape-compile-or-patch-range! enc mlo le B pos0 #f akb)))
                  (set! segs (cons (vector 'mark (fx+ k 1)) (cons (vector 'seg u3 n3) segs)))
                  (set! tot-nd (fx+ tot-nd n3))
                  (lp (fx+ k 1) le))
                (begin
                  (set! segs (cons (vector 'mark (fx+ k 1)) segs))
                  (lp (fx+ k 1) mlo))))
            (lp (fx+ k 1) mlo)))))
    (let ((tape (%ensure-tape! tbl (fx+ tot-nd 16))) (cur 0) (p0-acc '()) (p1-acc '())
          (sd-v (make-s32vector cnt 1)) (ok-tpl? #t) (ok-g? #t))
      (pack-gpu-dispatch-256b! tape 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
      (set! cur 1)
      (for-each
        (lambda (it)
          (when ok-g?
            (case (vector-ref it 0)
              ((mark)
               (s32vector-set! sd-v (vector-ref it 1) cur))
              ((seg)
               (let ((su (vector-ref it 1)) (nd (vector-ref it 2)))
                 (when (fx> nd 0)
                   (let ((boff (fx* cur +dev-disp-bytes+)))
                     (subu8vector-move! su 0 (fx* nd +dev-disp-bytes+) tape boff)
                     (unless (%patch-seg-recurrent-gates! tbl B tape boff nd h-mf)
                       (set! ok-g? #f))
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
               (set! cur (fx+ cur 1)))
              ((moe)
               (let* ((lay  (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                      (H    (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                      (E    (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum))
                      (act  (:- (lay-act-fn lay) :fixnum))
                      (kmin (fxmax 1 (fxmin K kmin-root))))
                 (pack-gpu-dispatch-256b! tape cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%cdiv ff-e 4) (fx* B K) 1 64 1 1
                   (list (list 0 (%h-dev (s32vector-ref gbufs li))) (list 1 (%h-dev (s32vector-ref ubufs li)))
                         (list 2 (%h-dev (:- (lay-b-ids-fn lay) :fixnum))) (list 3 (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                         (list 4 (%h-dev (:- (lay-b-hm-fn lay) :fixnum))) (list 5 (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                         (list 6 (%h-dev (s32vector-ref wbufs li))) (list 7 h-mf))
                   (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root-q16) (list 13 fl-spec-q16)
                         (list 14 (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand kmin 255) 8) (fxand act 255))))))
                 (pack-gpu-dispatch-256b! tape (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%cdiv H 4) B 1 256 1 1
                   (list (list 0 (%h-dev (s32vector-ref dbufs li))) (list 1 (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                         (list 2 (%h-dev (:- (lay-b-act-fn lay) :fixnum))) (list 3 (%h-dev (s32vector-ref wbufs li)))
                         (list 4 (%h-dev (:- (lay-b-ym-fn lay) :fixnum))) (list 5 h-mf))
                   (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                 (set! cur (fx+ cur 2)))))))
        (reverse segs))
      (values ok-g? tape cur (list->u32vector (reverse p0-acc)) (list->u32vector (reverse p1-acc)) ok-tpl? sd-v))))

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
       (lay-K-fn : :procedure) (lay-act-fn : :procedure) (tail-tape-pair #f) (slice-ctx #f))
  (let* ((ws (graph-tape-encoder-ws4 enc)) (_ws ((graph-tape-encoder-wave-state-fn enc) ws))
         (save-r (u32vector-ref ws 0)) (gdn-ro (u32vector-ref ws 1)))
    (if (and (expert-slab-split-ind-table-has-recurrent? tbl) (fx> B 1) (fx= gdn-ro 0))
      (values -2 #f)
      (let* ((mf-id  (expert-slab-split-ind-table-miss-flag-buf tbl))
             (ext-nd (if (pair? tail-tape-pair) (cdr tail-tape-pair) 0))
             (sl-ok? (and (vector? slice-ctx) (fx>= s (vector-ref slice-ctx 0))
                          (fx< (fx- s (vector-ref slice-ctx 0)) (s32vector-length (vector-ref slice-ctx 3)))))
             (sl-sd  (if sl-ok? (s32vector-ref (vector-ref slice-ctx 3) (fx- s (vector-ref slice-ctx 0))) 0))
             (sl-nd1 (if sl-ok? (split-ind-suffix-slice-nd sl-sd (vector-ref slice-ctx 2)) 0)))
        (if (fx> sl-nd1 0)
          (let* ((uA (:- (vector-ref slice-ctx 1) :u8vector)) (nA (:- (vector-ref slice-ctx 2) :fixnum))
                 (tbuf (%ensure-tape! tbl (fx+ sl-nd1 ext-nd 2))))
            (pack-gpu-dispatch-256b! tbuf 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
            (subu8vector-move! uA (fx* sl-sd +dev-disp-bytes+) (fx* nA +dev-disp-bytes+) tbuf +dev-disp-bytes+)
            (when (fx> ext-nd 0)
              (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) tbuf (fx* sl-nd1 +dev-disp-bytes+)))
            (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
            (let ((tk (gpu-prog-submit-tape! prog tbuf (fx+ sl-nd1 ext-nd) 0)))
              (if (or (fx< tk 0) (not (fx= (gpu-prog-wait-ticket! prog tk) 0))) (values -1 slice-ctx)
                (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                  (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) slice-ctx)))))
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
            (let-values (((ok-g? tape base-nd sctx)
                          (if (not use-c?)
                            (let-values (((og u n _p0 _p1 _ok _sd)
                                          (%assemble-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root
                                            lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                            lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                              (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                  (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                              (values og u n #f))
                            (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
                                   (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
                                   (tokb  (if (and (vector? rb) (fx> (vector-length rb) 0)) (vector-ref rb 0) -1))
                                   (planb (if (and (vector? rb) (fx> (vector-length rb) 1)) (vector-ref rb 1) -1))
                                   (lm-t  (if blk-lm? (fp-lmhead-row-offset B) 0))
                                   (key   (list s e B blk-lo blk-hi blk-lm? lm-t akb fl-root-q16 fl-spec-q16 kmin-root save-r gdn-ro comp?
                                                (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                                                (graph-tape-encoder-shortlist-buf-id enc) (graph-tape-encoder-shortlist-len enc)
                                                tokb planb))
                                   (ht    (expert-slab-split-ind-table-sb-cache tbl))
                                   (ent   (hash-get ht key)))
                              (if ent
                                (let ((u (vector-ref ent 0)) (n (vector-ref ent 1)) (sdv (vector-ref ent 4)))
                                  (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                                  (if (or (not comp?)
                                          (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
                                    (values #t u n (vector s u n sdv))
                                    (let-values (((og u2 n2 _p0 _p1 _ok _sd)
                                                  (%assemble-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root
                                                    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                                    lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                                      (values og u2 n2 #f))))
                                (let-values (((og tA nA p0v p1v ok-tpl? sdv)
                                              (%assemble-sb! tbl enc lvec s e B blk-lo blk-hi pos0 blk-lm? akb fl-root-q16 fl-spec-q16 kmin-root
                                                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                                lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn)))
                                  (if (and og ok-tpl?
                                           (or (not comp?)
                                               (graph-tape-patch-oopp-kv-pos! enc tA p0v p1v)))
                                    (let ((uA (make-u8vector (fx* (fx+ nA 16) +dev-disp-bytes+) 0)))
                                      (subu8vector-move! tA 0 (fx* nA +dev-disp-bytes+) uA 0)
                                      (hash-put! ht key (vector uA nA p0v p1v sdv))
                                      (when (split-ind-batch-cold-compile-observed? B og #t cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (set! (graph-tape-encoder-cache-misses enc)
                                        (fx+ (graph-tape-encoder-cache-misses enc) 1))
                                      (values #t uA nA (vector s uA nA sdv)))
                                    (begin
                                      (when (split-ind-batch-cold-compile-observed? B og #f cm0 (graph-tape-encoder-cache-misses enc))
                                        (set! (expert-slab-split-ind-table-batch-sb-compiles tbl)
                                          (fx+ (expert-slab-split-ind-table-batch-sb-compiles tbl) 1)))
                                      (values og tA nA #f)))))))))
              (if (not ok-g?)
                (values -2 #f)
                (begin
                  (when (fx> ext-nd 0)
                    (subu8vector-move! (car tail-tape-pair) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* base-nd +dev-disp-bytes+)))
                  (gpu-prog-write-u32! prog mf-id 0 (expert-slab-split-ind-table-zero-u32 tbl) 1)
                  (let ((tk (gpu-prog-submit-tape! prog tape (fx+ base-nd ext-nd) 0)))
                    (if (fx< tk 0) (values -1 sctx)
                      (let ((wrc (gpu-prog-wait-ticket! prog tk)))
                        (if (not (fx= wrc 0)) (values -1 sctx)
                          (let ((mv (expert-slab-split-ind-table-miss-u32 tbl)))
                            (gpu-prog-read-u32! prog mf-id 0 mv 1) (values (u32vector-ref mv 0) sctx)))))))))))))))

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
           (std-ok? (live-recurrent-split-single-cb-batch-admissible?
                      (expert-slab-split-ind-table-closed? t)
                      (expert-slab-split-ind-table-has-recurrent? t)
                      #t (expert-slab-split-ind-table-gated-rec-ready? t)
                      B max-b cap E fl-eff cd bkl-p ex-p))
           (ckpt-mode-b?
             (and (not std-ok?)
                  (overram-linear-checkpointed-mode-b-admissible?
                    (expert-slab-split-ind-table-closed? t)
                    (expert-slab-split-ind-table-has-recurrent? t)
                    #t (expert-slab-split-ind-table-gated-rec-ready? t)
                    (fx>= (expert-slab-split-ind-table-save-res-buf t) 0)
                    B max-b (:- (gpu-program-wave-gdn-readonly? prog) :fixnum)
                    cap E K live-hot cd bkl-p))))
      (cond
        ((fx> cd 0)
         (set! (expert-slab-split-ind-table-cooldown-left t) (fx- cd 1)) #f)
        ((not (or std-ok? ckpt-mode-b?))
         #f)
        (else
         (let* ((m       (vector-length lvec))
                (entries (expert-slab-split-ind-table-moe-entry-ops t))
                (ends    (expert-slab-split-ind-table-layer-end-ops t))
                (b-res   (expert-slab-split-ind-table-b-res t))
                (sres    (expert-slab-split-ind-table-save-res-buf t))
                (rb      (expert-slab-split-ind-table-res-bytes t))
                (b-rb    (fx* B rb))
                (l-str   (fx* max-b rb))
                (full?   (or (split-ind-full-1cb-batch-admissible?
                               B res-floor-q16 cap E (expert-slab-split-ind-table-consec-clean t))
                             (live-single-cb-mode-a-cert-admissible?
                               1 cap E fl-eff (fx>= m 8) (expert-slab-split-ind-table-consec-clean t) 1 bkl-p ex-p)))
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
                             (cons (vector s (if (fx= hi op-end) (fx- m 1) e) lo hi (and (fx= hi op-end) lm?) #f) acc)))))))
           (let hlp ((hs blocks) (hits-n 0) (misses-n 0) (bailed? #f))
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
                      (htpair (and (null? (cdr hs)) tpair (not (vector-ref tb 2)) tpair)))
                 (let-values (((mf sctx1)
                               (%run-superblock!
                                 t prog enc lvec s e B lo hi pos0 hlm? akb fl-root fl-spec kmin-r
                                 lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                                 lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn htpair sctx0)))
                   (cond
                     ((fx= mf -2)
                      ;; Aborted BEFORE GPU submission -> safe to decline to exact path!
                      (if (and (fx= lo op-start) (fx= misses-n 0)) #f
                        (let ((etk (run-exact-subrange! lo op-end (if lm? 1 0))))
                          (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0))) -1 (hlp '() hits-n (fx+ misses-n 1) #t)))))
                     ((fx= mf 0)
                      (when htpair (vector-set! tb 2 #t))
                      (set! (expert-slab-split-ind-table-superblock-hits t) (fx+ (expert-slab-split-ind-table-superblock-hits t) 1))
                      (hlp (cdr hs) (fx+ hits-n 1) misses-n bailed?))
                     (else
                      ;; Exact post-`A_m` in-place recovery + O(1) suffix-slice continuation!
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
                            (let* ((m-lo (s32vector-ref entries miss-li))
                                   (m-hi (if (fx= mk e) hi (s32vector-ref ends miss-li))))
                              (gpu-prog-copy-buf! prog sres (fx* miss-li l-str) prog b-res 0 b-rb)
                              (let ((etk (run-exact-subrange! m-lo m-hi (if (and (fx= m-hi hi) hlm?) 1 0))))
                                (if (or (fx< etk 0) (not (fx= (gpu-prog-wait-ticket! prog etk) 0)))
                                  -1
                                  (cond
                                    ((and (fx= m-hi op-end) (null? (cdr hs)))
                                     (hlp '() hits-n nm bailed?))
                                    ((split-ind-rate-gated-bailout? nm mk m max-mm)
                                     (set! (expert-slab-split-ind-table-cooldown-left t) (split-ind-bailout-cooldown hits-n))
                                     (let ((ttk (run-exact-subrange! m-hi op-end (if lm? 1 0))))
                                       (if (or (fx< ttk 0) (not (fx= (gpu-prog-wait-ticket! prog ttk) 0))) -1 (hlp '() hits-n nm #t))))
                                    ((and (fx< mk e) (fx< m-hi hi))
                                     (hlp (cons (vector (fx+ mk 1) e m-hi hi hlm? sctx1) (cdr hs)) hits-n nm bailed?))
                                    (else
                                     (hlp (cdr hs) hits-n nm bailed?)))))))))))))))))))))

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
            (set! (expert-slab-split-ind-table-miss-flag-buf t) -1))))))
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
            (cons 'split-ind-last-miss-lay (expert-slab-split-ind-table-last-miss-layer t))))))
