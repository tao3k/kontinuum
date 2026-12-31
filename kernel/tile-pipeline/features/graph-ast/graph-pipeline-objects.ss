;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True POO Kernel-Pipeline Prototype Hierarchy & JSON-Profile Registry
;;; (`kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects.ss`).
;;;
;;; 100% Pure Homoiconic `compiler/abi/c-ast.ss` CST Composition (ZERO `string-append`,
;;; ZERO raw MSL strings, ZERO hardcoded device-specific Scheme prototypes!):
;;;   1. 3-in-1 unified `json-proto` decoder (`./profiles/default.json` + delta profiles)
;;;   2. POO prototype method inheritance (`.emit-base-unit`, `.emit-batch-unit`,
;;;      `.emit-base-msl`, `.emit-batch-msl`, `.stage-libraries!`, `.stage-amx!`,
;;;      `.stage-all!`) validated by `c-tree-validate!` before unparsing via `c-tree->string`
;;;   3. Declarative JSON profile registry (`resolve-graph-pipeline-profile`,
;;;      `active-graph-pipeline-profile`, `register-graph-pipeline-json-file!`,
;;;      `graph-pipeline-override`) so hardware/tuning profiles live in JSON data,
;;;      not hardcoded Scheme symbols!

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .@ .call .+ force-object)
        (only-in :clan/poo/type define-type Record String Bool List validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-moe-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-hc-ssm-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops fnv32-string fnv32-u8-slice)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le str-find-sub)
        (only-in :tao3k/kontinuum/std/algorithms/cold-boot-and-mmap-prefill-policy
                 +artifact-cache-magic+
                 +artifact-cache-version+
                 artifact-cache-entry-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-ms
                 host-storage-create-directory*
                 host-storage-delete-file
                 host-storage-directory-files
                 host-storage-file-exists?
                 host-storage-file-info
                 host-file-info-size
                 host-file-info-mtime-s
                 host-storage-path-expand
                 host-storage-read-file-u8vector
                 host-storage-rename-file
                 host-storage-write-file-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-command-line
                 host-process-current-directory)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-cache-subpath))

(export
  GraphKernelPipelineContract
  GraphKernelPipelineBase.
  register-graph-pipeline-profile!
  register-graph-pipeline-json-file!
  registered-graph-pipeline-profiles
  resolve-graph-pipeline-profile
  active-graph-pipeline-profile
  graph-pipeline-override
  kmsl-generator-tracked-files
  kmsl-required-base-symbols
  kmsl-required-batch-symbols
  kmsl-payload-missing-symbols
  kmsl-symbol-seal-admissible?
  kmsl-symbol-reject-count)

(def +msl-lib-slot-base+     0)
(def +msl-lib-slot-batch+    1)
(def +amx-slot-qmm-large+    0)
(def +amx-slot-lmhead-large+ 2)
(def +amx-slot-qmm-small+    5)
(def +amx-slot-lmhead-small+ 6)

(define-type GraphKernelPipelineContract
  (Record
   name:              [String]
   target-id:         [String]
   amx-bm-small:      [Integer]
   amx-bm-large:      [Integer]
   moe-csmall-cutoff: [Integer]
   moe-amx-bm:        [Integer]
   hc-down-bn:        [Integer]
   gdn-mode:          [String]
   amx-qsyms:         [(List String)]
   enable-small-tile: [Bool]))

(def GraphPipelineDefaultJson
  (let ((p (json-proto GraphKernelPipelineContract "../../profiles/default.json")))
    (force-object p)
    p))

(def +poo-staged-lib-cache+ (make-concurrent-table 16 equal? equal?-hash))
(def +poo-staged-amx-cache+ (make-concurrent-table 32 equal? equal?-hash))
(def +poo-msl-source-cache+ (make-concurrent-table 16 equal? equal?-hash))

;; Fail-closed content-addressed disk cache for deterministic `.emit-base-msl`
;; and `.emit-batch-msl` (~3.01 MiB Scheme AST -> MSL unparse), cutting cold boot
;; MSL emission from ~2,730 ms to < 5 ms while invalidating on any generator edit.
(def +kmsl-header-bytes+ 32)
(def +kmsl-u31-mask+ #x7FFFFFFF)
(def +kmsl-graph-ast-dir+ "kernel/tile-pipeline/features/graph-ast")
(def *msl-disk-cache-faults* (make-atomic-fxbox 0))
(def *msl-disk-cache-symbol-rejects* (make-atomic-fxbox 0))
(def (kmsl-symbol-reject-count) => :fixnum
  (atomic-fxbox-ref *msl-disk-cache-symbol-rejects* (memory-order acquire)))
(def (%msl-disk-cache-record-fault! _e)
  (atomic-fxbox-fetch-add! *msl-disk-cache-faults* 1 (memory-order relaxed))
  #f)

;; Required direct path kernel symbols sealed into slot-1 (`batch`) `.kmsl` cache (`AR-10` / `FI-1`).
;; If a cached `.kmsl` lacks ANY symbol below, it is auto-invalidated & regenerated from Scheme AST.
(def +kmsl-required-batch-symbols+
  '("mg_moe_gu_ind_q4_k"
    "mg_moe_gu_split_ind_iq4xs"
    "mg_moe_gu_split_ind_q5_k"
    "mg_moe_down_ind_q4_k"
    "mg_moe_down_ind_q6_k"
    "mg_moe_down_ind_iq4xs"
    "mg_moe_down_ind_q5_0"
    "mg_moe_down_ind_q8_0"
    "mg_moe_ind_coalesce_b"
    "mg_moe_gu_ind_coal_q4_k"
    "mg_moe_gu_ind_coal_q4_0"
    "mg_moe_gu_ind_coal_q2_0"
    "mg_moe_down_ind_coal_q2_0"
    "mg_requant_q4_0_to_q2_0"
    "mg_requant_q5_0_to_q2_0"
    "mg_requant_q8_0_to_q2_0"
    "mg_requant_q4_k_to_q2_0"
    "mg_requant_q6_k_to_q2_0"
    "mg_requant_q4_0_to_q3_nu32"
    "mg_requant_q5_0_to_q3_nu32"
    "mg_requant_q8_0_to_q3_nu32"
    "mg_requant_q4_k_to_q3_nu32"
    "mg_requant_q6_k_to_q3_nu32"
    "mg_moe_down_ind_coal_q8_0"
    "mg_moe_down_ind_coal_q5_0"
    "mg_moe_down_ind_coal_q4_0"
    "mg_moe_down_ind_coal_q4_k"
    "mg_moe_down_ind_coal_q6_k"
    "mg_moe_gu_ind_hot_amx_q4_k"
    "mg_moe_gu_ind_hot_amx_q4_0"
    "mg_moe_down_ind_hot_amx_q8_0"
    "mg_moe_down_ind_hot_amx_q5_0"
    "mg_moe_down_ind_hot_amx_q4_0"
    "mg_moe_gu_ind_hot_sx_q4_k"
    "mg_moe_gu_ind_hot_sx_q4_0"
    "mg_moe_down_ind_hot_sx_q8_0"
    "mg_moe_down_ind_hot_sx_q5_0"
    "mg_moe_down_ind_hot_sx_q4_0"
    "mg_moe_gu_ind_hot_pk_f32_q4_k"
    "mg_moe_gu_ind_hot_pk_f32_q4_0"
    "mg_moe_down_ind_hot_pk_f32_q8_0"
    "mg_moe_down_ind_hot_pk_f32_q5_0"
    "mg_moe_down_ind_hot_pk_f32_q4_0"
    "mg_moe_down_ind_hot_pk_f32_q4_k"
    "mg_moe_down_ind_hot_pk_f32_q6_k"
    "mg_moe_gu_ind_hot_pk_w4_f32_q4_k"
    "mg_moe_gu_ind_hot_pk_w4_bk128_f32_q4_k"
    "mg_moe_gu_ind_hot_pk_w8_bk128_bn32_f32_q4_k"
    "mg_moe_gu_ind_hot_pk_w4_f32_q4_0"
    "mg_moe_down_ind_hot_pk_w4_f32_q8_0"
    "mg_moe_down_ind_hot_pk_w4_f32_q5_0"
    "mg_moe_down_ind_hot_pk_w4_f32_q4_0"
    "mg_moe_down_ind_hot_pk_w4_f32_q4_k"
    "mg_moe_down_ind_hot_pk_w4_f32_q6_k"
    "mg_moe_gu_ind_hot_pk_w4_bk128_v16_f32_q4_k"
    "mg_moe_gu_ind_hot_pk_w4_v16_f32_q4_0"
    "mg_moe_down_ind_hot_pk_w4_v16_f32_q8_0"
    "mg_moe_down_ind_hot_pk_w4_v16_f32_q5_0"
    "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_0"
    "mg_moe_down_ind_hot_pk_w4_v16_f32_q4_k"
    "mg_moe_down_ind_hot_pk_w4_v16_f32_q6_k"
    "mg_moe_gu_ind_hot_reg_q4_k"
    "mg_moe_down_ind_hot_reg_q8_0"
    "mg_shexp_dn_sx_q5_0_m8"
    "mg_qmm_sx_q5_0_m8"
    "mg_moe_gu_ind_pk_f32_q4_k"
    "mg_moe_gu_ind_pk_f32_q4_0"
    "mg_moe_dn_ind_pk_f32_q8_0"
    "mg_moe_dn_ind_pk_f32_q5_0"
    "mg_moe_dn_ind_pk_f32_q4_k"
    "mg_moe_dn_ind_pk_f32_q4_0"
    "mg_moe_dn_ind_pk_f32_q6_k"
    "mg_gdn_conv1d_silu_b_gated"
    "mg_gdn_recurrence_b1_gated"
    "mg_gdn_recurrence_narrow_b_gated"
    "mg_gdn_recurrence_b_gated"
    "mg_gdn_recurrence_c16_b_gated"
    "mg_ple_gate_and_conv_b_gated"
    "mg_ple_gate_and_conv_mimo_b"
    "mg_moe_coalesce_wave_buckets"
    "mg_moe_coalesce_res_1cb"
    "mg_moe_reduce_k_renorm_f32"
    "mg_moe_gu_camx_wave_q4_k"
    "mg_moe_gu_split_camx_wave_iq4xs"
    "mg_moe_gu_split_camx_wave_q5_k"
    "mg_moe_dn_camx_wave_q5_0"
    "mg_moe_dn_camx_wave_q4_k"
    "mg_moe_dn_camx_wave_q5_k"
    "mg_moe_dn_camx_wave_q6_k"
    "mg_moe_dn_camx_wave_q8_0"
    "mg_moe_dn_camx_wave_iq4xs"
    "mg_moe_reduce_k_f32"
    "mg_dflash_bf16_to_q4_0"
    "mg_dflash_f32_to_q4_0"
    "mg_dflash_tap_scatter_f16_b"
    "mg_dflash_gather_f16_to_f32_b"
    "mg_dflash_ctx_kv_write_f16_b"
    "mg_dflash_bidir_attn_sw_f16_b"
    "mg_dflash_cbn_reduce_top2_b"
    "mg_router_proj_amx_b"
    "mg_hc_up_camx_m32_q8_0"
    "mg_ple_gate_prep_b"
    "mg_ple_conv_fir_b"
    "mg_ple_conv_hist_commit_b"
    "mg_qmm_zshift_q4_k_m2"
    "mg_qmm_zshift_q4_k_m4"
    "mg_qmm_zshift_q4_k_m8"
    "mg_qmm_zshift_q5_0_m1"
    "mg_qmm_zshift_q5_0_m2"
    "mg_glu_zshift_q4_k_m2"
    "mg_glu_zshift_q4_k_m4"
    "mg_glu_zshift_q4_k_m8"
    "mg_qmm_zshift_q6_k_m1"
    "mg_qmm_zshift_q6_k_m2"
    "mg_qmm_zshift_q6_k_m4"
    "mg_qmm_zshift_q6_k_m8"
    "mg_shexp_down_zshift_q6_k_m1"
    "mg_shexp_down_zshift_q6_k_m2"
    "mg_shexp_down_zshift_q6_k_m4"
    "mg_shexp_down_zshift_q4_k_m1"
    "mg_shexp_down_zshift_q4_k_m2"
    "mg_shexp_down_zshift_q4_k_m4"
    "mg_qmm_narrow_bf16_m4"
    "mg_mtp_step_bridge_b"
    "mg_glu_zshift_q4_0_m4"
    "mg_lmhead_zshift_q6_k_m1"
    "mg_lmhead_zshift_q6_k_m2"
    "mg_lmhead_zshift_q6_k_m4"
    "mg_lmhead_zshift_q6_k_m8"
    "mg_router_tri_norm_b"
    "mg_qmm_pk_v8_f16_q4_k_w4"
    "mg_qmm_pk_v8_f16_q4_k_bk128"
    "mg_qmm_pk_v8_f32_q4_k_bk128"
    "mg_qmm_pk_v8_f32_q4_k_bk128_bn32"
    "mg_glu_pk_v8_f16_q4_k_bk128"
    "mg_glu_pk_v8_f32_q4_k_bk128"
    "mg_glu_pk_v8_f32_q4_k_bk128_bn32"
    "mg_qmm_pk_v8_f16_q5_0_w4"
    "mg_qmm_pk_v8_f32_q5_0_w4"
    "mg_qmm_pk_v8_f16_q6_k_w4"
    "mg_qmm_pk_v8_f16_q6_k_bk128"
    "mg_qmm_pk_v8_f32_q6_k_bk128"
    "mg_lmhead_pk_v8_f16_q6_k_bk128"
    "mg_lmhead_pk_v8_f32_q6_k_bk128"
    "mg_gqa_rsh_d128_b"
    "mg_gqa_rsh_d256_b"
    "mg_gqa_rsh_d512_b"
    "mg_gqa_amx_d256_b"
    "mg_gqa_amx_d512_b"
    "mg_gqa_amx_sk_reduce_b"
    "mg_qmm_pk_v8_f16_q8_0_w4"
    "mg_qmm_pk_v16_f32_q4_k_bk128_bn32"
    "mg_qmm_pk_v16_f16_q6_k_bk128"
    "mg_qmm_pk_v16_f32_q6_k_bk128"
    "mg_qmm_pk_v16_f16_q5_0_w4"
    "mg_qmm_pk_v16_f16_q8_0_w4"
    "mg_lmhead_shortlist_r1_pk_v16_f16_q6_k"
    "mg_lmhead_shortlist_r1_pk_v16_f16_q4_0"
    "mg_dflash_bidir_attn_sw_amx_f16_b"
    "mg_dflash_bidir_attn_sw_amx_hd128_f16_b"
    "mg_dflash_bidir_attn_sw_amx_sk_f16_b"
    "mg_dflash_bidir_attn_sw_sk_reduce_f16_b"
    "mg_dflash_qk_rmsnorm_dual_b"
    "mg_qmm_q4gpu_multi3_m8"
    "mg_qmm_q4gpu_multi3_m16"
    "mg_qmm_q4reg_dk_multi3_m1"
    "mg_pack_q4k_gpu_tile"
    "mg_qmm_q4kgpu_m8"
    "mg_qmm_q4kgpu_m16"
    "mg_glu_q4kgpu_m8"
    "mg_glu_q4kgpu_m16"
    "mg_qmm_q4kgpu_multi3_m8"
    "mg_qmm_q4kgpu_multi3_m16"
    "mg_qmm_q4kgpu_sk_m8"
    "mg_qmm_q4kgpu_sk_m16"
    "mg_qmm_kmajor_pf_f32_q4_k_m8"
    "mg_qmm_kmajor_pf_f32_q4_k_m16"
    "mg_glu_kmajor_pf_f32_q4_k_m8"
    "mg_glu_kmajor_pf_f32_q4_k_m16"
    "mg_qmm_kmajor_pf_f32_q6_k_m8"
    "mg_qmm_kmajor_pf_f32_q6_k_m16"
    "mg_lmhead_kmajor_pf_f32_q6_k_m8"
    "mg_lmhead_kmajor_pf_f32_q6_k_m16"
    "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m8"
    "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m16"
    "mg_qmm_kmajor_pf_f32_q8_0_m8"
    "mg_qmm_kmajor_pf_f32_q8_0_m16"
    "mg_qmm_kmajor_pf_f32_q5_0_m8"
    "mg_qmm_kmajor_pf_f32_q5_0_m16"
    "mg_qmm_kmajor_pf_f32_q4_0_m8"
    "mg_qmm_kmajor_pf_f32_q4_0_m16"
    "mg_glu_kmajor_pf_f32_q4_0_m8"
    "mg_glu_kmajor_pf_f32_q4_0_m16"
    "mg_moe_gu_ind_coal_16l_q4_k"
    "mg_moe_gu_ind_coal_16l_q4_0"
    "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_k"
    "mg_moe_gu_ind_hot_kmajor_pf_w8_f32_q4_0"
    "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_k"
    "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q8_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q5_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q4_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q4_k"
    "mg_moe_down_ind_hot_kmajor_pf_w4_f32_q6_k"
    "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q8_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q5_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_0"
    "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_k"
    "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q6_k"
    "mg_splitk_reduce_post_rmsnorm_f32"
    "mg_gdn_recurrence_c16_b"
    "mg_hc_down_sb_tt"
    "mg_hc_down_inject_b_tt"
    "mg_shexp_down_add_sb_tt"
    "mg_shexp_down_add_b_tt"
    "mg_hc_down_v4_bf16_m1"
    "mg_hc_up_v4_bf16_m1"
    "mg_qmm_narrow_bf16_m1"
    "mg_hc_post_inject_rmsnorm_b"
    "mg_gdn_conv1d_silu_l2norm_b_gated"))

;; Required base-slot (`slot = 0`) kernel symbols sealed into `base-*.kmsl` (`Law OMR-8`).
(def +kmsl-required-base-symbols+
  '("mg_moe_gu_split_q4_k"
    "mg_moe_gu_split_q5_k"
    "mg_moe_gu_split_q8_0"
    "mg_moe_down_q6_k"
    "mg_shexp_down_add_q5_k"
    "mg_shexp_down_add_q6_k"
    "mg_hc_down_inject_q5_k"))

(def (kmsl-required-base-symbols) +kmsl-required-base-symbols+)

(def (kmsl-required-batch-symbols) +kmsl-required-batch-symbols+)

(def (%kmsl-str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf)))
    (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))

(def (%kmsl-sort-strings (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((x (:- (car r) :string)) (ys acc))
            (if (or (null? ys) (string<=? x (:- (car ys) :string)))
              (cons x ys)
              (cons (car ys) (ins x (cdr ys)))))))))

;; Pure Lean-bound KMSL header symbol-seal guard (`ZB-3`,
;; `kmslSymbolSealAdmissible` in `ZeroBarrierDenseWaveAndKmslSealLaw.lean`):
;; permits O(1) warm `.kmsl` load strictly when payload checksum `stored-ck == comp-ck`
;; AND header offset-28 symbol-set digest `stored-sym-dig > 0` matches `active-sym-dig`.
(def (kmsl-symbol-seal-admissible?
       (stored-ck : :fixnum)
       (comp-ck : :fixnum)
       (stored-sym-dig : :fixnum)
       (active-sym-dig : :fixnum)) => :boolean
  (and (fx= stored-ck comp-ck)
       (fx> stored-sym-dig 0)
       (fx= stored-sym-dig active-sym-dig)))

(def *kmsl-req-syms-digest*
  (delay
    (let ((d (fxand (fnv32-string (apply string-append
                                         (map (lambda (s) (string-append s ";"))
                                              +kmsl-required-batch-symbols+)))
                    +kmsl-u31-mask+)))
      (if (fx> d 0) d 1))))

(def *kmsl-req-base-syms-digest*
  (delay
    (let ((d (fxand (fnv32-string (apply string-append
                                         (map (lambda (s) (string-append s ";"))
                                              +kmsl-required-base-symbols+)))
                    +kmsl-u31-mask+)))
      (if (fx> d 0) d 1))))

(def (%kmsl-req-base-syms-digest) => :fixnum
  (:- (force *kmsl-req-base-syms-digest*) :fixnum))

(def (%kmsl-req-syms-digest) => :fixnum
  (:- (force *kmsl-req-syms-digest*) :fixnum))

(def (%kmsl-ident-char? (c : :char)) => :boolean
  (let ((i (char->integer c)))
    (or (and (fx>= i 97) (fx<= i 122))
        (and (fx>= i 65) (fx<= i 90))
        (and (fx>= i 48) (fx<= i 57))
        (fx= i 95))))

;; Single-pass O(N) kernel symbol table extractor (`ZB-3`): scans `kernel void <ident>(`
;; once over `msl-str` (~12 ms on 4.44 MB vs 1,165 ms for 101x `str-find-sub`!), falling
;; back to `str-find-sub` only for symbols absent from the kernel table (e.g. helpers).
(def (%kmsl-extract-kernel-set (msl-str : :string))
  (let ((ht  (make-hash-table))
        (n   (string-length msl-str))
        (lim (fx- (string-length msl-str) 13)))
    (let lp ((i 0))
      (when (fx< i lim)
        (if (and (char=? (string-ref msl-str i) #\k)
                 (char=? (string-ref msl-str (fx+ i 1)) #\e)
                 (char=? (string-ref msl-str (fx+ i 2)) #\r)
                 (char=? (string-ref msl-str (fx+ i 3)) #\n)
                 (char=? (string-ref msl-str (fx+ i 4)) #\e)
                 (char=? (string-ref msl-str (fx+ i 5)) #\l)
                 (char=? (string-ref msl-str (fx+ i 6)) #\space)
                 (char=? (string-ref msl-str (fx+ i 7)) #\v)
                 (char=? (string-ref msl-str (fx+ i 8)) #\o)
                 (char=? (string-ref msl-str (fx+ i 9)) #\i)
                 (char=? (string-ref msl-str (fx+ i 10)) #\d)
                 (char=? (string-ref msl-str (fx+ i 11)) #\space))
          (let skip-ws ((p (fx+ i 12)))
            (if (and (fx< p n) (char=? (string-ref msl-str p) #\space))
              (skip-ws (fx+ p 1))
              (let scan-id ((q p))
                (if (and (fx< q n) (%kmsl-ident-char? (string-ref msl-str q)))
                  (scan-id (fx+ q 1))
                  (begin
                    (when (and (fx> q p) (fx< q n) (char=? (string-ref msl-str q) #\())
                      (hash-put! ht (substring msl-str p q) #t))
                    (lp (fxmax (fx+ i 12) q)))))))
          (lp (fx+ i 1)))))
    ht))

(def (kmsl-payload-missing-symbols (msl-str : :string)
                                   (req-syms : :list := +kmsl-required-batch-symbols+))
  (let ((kset (%kmsl-extract-kernel-set msl-str)))
    (let lp ((rs req-syms) (miss '()))
      (if (null? rs)
        (reverse miss)
        (let ((sym (car rs)))
          (lp (cdr rs)
              (if (or (hash-get kset sym)
                      (str-find-sub msl-str (string-append sym "(")))
                miss
                (cons sym miss))))))))

(def (%kmsl-dir-ss-files rel-dir cwd)
  (let ((adir (host-storage-path-expand rel-dir cwd)))
    (with-catch
      (lambda (e) (%msl-disk-cache-record-fault! e) '())
      (lambda ()
        (if (host-storage-file-exists? adir)
          (let* ((raw  (host-storage-directory-files adir))
                 (ss   (let lp ((xs raw) (acc '()))
                         (if (null? xs)
                           acc
                           (let ((nm (car xs)))
                             (lp (cdr xs)
                                 (if (and (string? nm) (%kmsl-str-suffix? nm ".ss"))
                                   (cons (string-append rel-dir "/" nm) acc)
                                   acc)))))))
            (%kmsl-sort-strings ss))
          '())))))

;; Complete 0-omission dependency closure (`AR-10` / `FI-2`): dynamically enumerates EVERY `.ss`
;; file in `kernel/tile-pipeline/features/graph-ast/` in deterministic sorted order.
(def (kmsl-generator-tracked-files (root-dir #f))
  (let ((cwd (if (and (string? root-dir) (fx> (string-length root-dir) 0))
               root-dir
               (host-process-current-directory))))
    (%kmsl-dir-ss-files +kmsl-graph-ast-dir+ cwd)))

(def (%kmsl-source-stamp)
  (with-catch
    (lambda (e) (%msl-disk-cache-record-fault! e) (values 0 -1))
    (lambda ()
      (let* ((cwd   (host-process-current-directory))
             (rels  (append (kmsl-generator-tracked-files cwd)
                            (%kmsl-dir-ss-files "kernel/tile-pipeline/features/tile-op-lattice" cwd)
                            (%kmsl-dir-ss-files "kernel/s-tile-lang" cwd)))
             (cnt   0)
             (mt-acc 0)
             (sig-parts '()))
        (for-each
          (lambda (rel)
            (let ((p (host-storage-path-expand rel cwd)))
              (when (host-storage-file-exists? p)
                (let* ((fi (host-storage-file-info p))
                       (sz (inexact->exact (floor (host-file-info-size fi))))
                       (mt (inexact->exact (floor (host-file-info-mtime-s fi)))))
                  (set! cnt (fx+ cnt 1))
                  (set! mt-acc (fxmax mt-acc (:- (bitwise-and mt +kmsl-u31-mask+) :fixnum)))
                  (set! sig-parts
                    (cons (string-append rel ":" (number->string sz) ":" (number->string mt) ";")
                          sig-parts))))))
          rels)
        (if (fx> cnt 0)
          (let* ((manifest-str (apply string-append
                                      (cons (string-append "n=" (number->string cnt) ";")
                                            (reverse sig-parts))))
                 (dig (fxand (fnv32-string manifest-str) +kmsl-u31-mask+)))
            (values (if (fx> dig 0) dig 1) mt-acc))
          (let ((bin (car (host-process-command-line))))
            (if (and (string? bin) (host-storage-file-exists? bin))
              (let ((fi (host-storage-file-info bin)))
                (values (fxmax 1 (:- (bitwise-and (inexact->exact (floor (host-file-info-size fi))) +kmsl-u31-mask+) :fixnum))
                        (:- (bitwise-and (inexact->exact (floor (host-file-info-mtime-s fi))) +kmsl-u31-mask+) :fixnum)))
              (values 0 -1))))))))

(def (%kmsl-cache-dir)
  (host-storage-path-expand (host-cache-subpath "msl-emit") (host-process-current-directory)))

(def (%kmsl-key-digest tag key-obj)
  (let ((s (call-with-output-string (lambda (p) (write (cons tag key-obj) p)))))
    (fxand (fnv32-string s) +kmsl-u31-mask+)))

(def (%kmsl-cache-path tag dig)
  (host-storage-path-expand (string-append (symbol->string tag) "-" (number->string dig 16) ".kmsl")
                            (%kmsl-cache-dir)))

(def (%kmsl-try-load tag key-obj)
  (let* ((dig   (%kmsl-key-digest tag key-obj))
         (cpath (%kmsl-cache-path tag dig)))
    (and (host-storage-file-exists? cpath)
         (with-catch
           %msl-disk-cache-record-fault!
           (lambda ()
             (let-values (((src-sz src-mt) (%kmsl-source-stamp)))
               (let* ((raw (host-storage-read-file-u8vector cpath))
                      (n   (and (u8vector? raw) (##u8vector-length raw))))
                 (and n
                      (fx>= n +kmsl-header-bytes+)
                      (let* ((mag    (:- (u8-ref-u32-le raw 0) :fixnum))
                             (ver    (:- (u8-ref-u32-le raw 4) :fixnum))
                             (st-sz  (:- (u8-ref-u32-le raw 8) :fixnum))
                             (st-mt  (:- (u8-ref-u32-le raw 12) :fixnum))
                             (plen   (:- (u8-ref-u32-le raw 16) :fixnum))
                             (st-ck  (:- (u8-ref-u32-le raw 20) :fixnum))
                             (st-dig (:- (u8-ref-u32-le raw 24) :fixnum))
                             (st-sym (:- (u8-ref-u32-le raw 28) :fixnum)))
                        (and (fx> plen 0)
                             (fx= (fx+ +kmsl-header-bytes+ plen) n)
                             (let ((comp-ck (fxand (fnv32-u8-slice raw +kmsl-header-bytes+ plen) +kmsl-u31-mask+)))
                               (and (artifact-cache-entry-admissible?
                                      mag ver src-sz src-mt st-sz st-mt st-ck comp-ck
                                      (fx= st-dig dig))
                                    ;; Zero-copy UTF-8 decode directly from `raw[32..n)` (`ZB-3` & `OMR-8`)
                                    (let* ((str      (utf8->string raw +kmsl-header-bytes+ n))
                                           (req-syms (cond ((eq? tag 'batch) +kmsl-required-batch-symbols+)
                                                           ((eq? tag 'base)  +kmsl-required-base-symbols+)
                                                           (else #f)))
                                           (req-dig  (cond ((eq? tag 'batch) (%kmsl-req-syms-digest))
                                                           ((eq? tag 'base)  (%kmsl-req-base-syms-digest))
                                                           (else 0)))
                                           (sealed?  (and req-syms
                                                          (kmsl-symbol-seal-admissible?
                                                            st-ck comp-ck st-sym req-dig))))
                                      (if (and req-syms
                                               (not sealed?)
                                               (pair? (kmsl-payload-missing-symbols str req-syms)))
                                        (begin
                                          (atomic-fxbox-fetch-add! *msl-disk-cache-symbol-rejects* 1 (memory-order relaxed))
                                          (with-catch %msl-disk-cache-record-fault!
                                                      (lambda () (host-storage-delete-file cpath)))
                                          #f)
                                        str))))))))))))))

(def (%kmsl-save! tag key-obj msl-str)
  (when (and (string? msl-str) (fx> (string-length msl-str) 0))
    (with-catch
      %msl-disk-cache-record-fault!
      (lambda ()
        (let-values (((src-sz src-mt) (%kmsl-source-stamp)))
          (when (and (fx> src-sz 0) (fx>= src-mt 0))
            (let* ((cdir  (%kmsl-cache-dir))
                   (_     (host-storage-create-directory* cdir))
                   (dig   (%kmsl-key-digest tag key-obj))
                   (cpath (%kmsl-cache-path tag dig))
                   (tmp   (string-append cpath "." (number->string (inexact->exact (floor (host-clock-now-ms)))) ".tmp"))
                   (pay   (string->utf8 msl-str))
                   (plen  (##u8vector-length pay))
                   (out   (make-u8vector (fx+ +kmsl-header-bytes+ plen) 0))
                   (ck    (fxand (fnv32-u8-slice pay 0 plen) +kmsl-u31-mask+)))
              (let* ((req-syms (cond ((eq? tag 'batch) +kmsl-required-batch-symbols+)
                                     ((eq? tag 'base)  +kmsl-required-base-symbols+)
                                     (else #f)))
                     (req-dig  (cond ((eq? tag 'batch) (%kmsl-req-syms-digest))
                                     ((eq? tag 'base)  (%kmsl-req-base-syms-digest))
                                     (else 0)))
                     (sym-seal (if (and req-syms
                                        (null? (kmsl-payload-missing-symbols msl-str req-syms)))
                                 req-dig
                                 0)))
                (u8-put-u32-le! out 0  +artifact-cache-magic+)
                (u8-put-u32-le! out 4  +artifact-cache-version+)
                (u8-put-u32-le! out 8  src-sz)
                (u8-put-u32-le! out 12 src-mt)
                (u8-put-u32-le! out 16 plen)
                (u8-put-u32-le! out 20 ck)
                (u8-put-u32-le! out 24 dig)
                (u8-put-u32-le! out 28 sym-seal))
              (subu8vector-move! pay 0 plen out +kmsl-header-bytes+)
              (host-storage-write-file-u8vector tmp out)
              (with-catch
                (lambda (e)
                  (%msl-disk-cache-record-fault! e)
                  (when (host-storage-file-exists? tmp)
                    (with-catch %msl-disk-cache-record-fault! (lambda () (host-storage-delete-file tmp)))))
                (lambda () (host-storage-rename-file tmp cpath)))
              #t))))))
  (void))

(.def (GraphKernelPipelineBase. self [GraphPipelineDefaultJson])
  .pipeline-key:
   (lambda ()
     (validate GraphKernelPipelineContract self)
     (list (.@ self target-id)
           (.@ self amx-bm-small)
           (.@ self amx-bm-large)
           (.@ self moe-csmall-cutoff)
           (.@ self moe-amx-bm)
           (.@ self hc-down-bn)
           (.@ self gdn-mode)
           (.@ self enable-small-tile)))

  .emit-base-unit:
   (lambda ()
     (let ((u (sexpr->c-tree
                (cons 'msl-unit
                      (append (emit-graph-quant-helpers-ast)
                              (emit-graph-base-gemv-ast)
                              (emit-graph-base-ops-ast)
                              (emit-graph-base-ssm-ast)))
                #f)))
       (c-tree-validate! u)
       u))

  .emit-batch-unit:
   (lambda ()
     (let ((u (sexpr->c-tree
                (cons 'msl-unit
                      (append (emit-graph-quant-helpers-ast)
                              (emit-graph-batch-core-ast)
                              (emit-graph-moe-ast (.@ self moe-csmall-cutoff)
                                                  (.@ self moe-amx-bm))
                              (emit-graph-hc-ssm-ast (.@ self hc-down-bn)
                                                     (.@ self gdn-mode))))
                #f)))
       (c-tree-validate! u)
       u))

  .emit-base-msl:
   (lambda ()
     (or (concurrent-table-ref +poo-msl-source-cache+ 'base #f)
         (let ((s (or (%kmsl-try-load 'base 'base)
                      (let ((gen (c-tree->string (.call self .emit-base-unit))))
                        (%kmsl-save! 'base 'base gen)
                        gen))))
           (concurrent-table-set! +poo-msl-source-cache+ 'base s)
           s)))

  .emit-batch-msl:
   (lambda ()
     (let* ((pkey (.call self .pipeline-key))
            (k    (cons 'batch pkey)))
       (or (concurrent-table-ref +poo-msl-source-cache+ k #f)
           (let ((s (or (%kmsl-try-load 'batch pkey)
                        (let ((gen (c-tree->string (.call self .emit-batch-unit))))
                          (%kmsl-save! 'batch pkey gen)
                          gen))))
             (concurrent-table-set! +poo-msl-source-cache+ k s)
             s))))

  .amx-slot-matrix:
   (lambda ()
     (let ((bm-lg (.@ self amx-bm-large))
           (bm-sm (.@ self amx-bm-small)))
       (append
         (list (list +amx-slot-qmm-large+    compose-graph-amx-qmm    bm-lg)
               (list +amx-slot-lmhead-large+ compose-graph-amx-lmhead bm-lg))
         (if (.@ self enable-small-tile)
           (list (list +amx-slot-qmm-small+    compose-graph-amx-qmm    bm-sm)
                 (list +amx-slot-lmhead-small+ compose-graph-amx-lmhead bm-sm))
           '()))))

  .stage-libraries!:
   (lambda (graph (force? #f))
     (let ((k0 (cons graph (cons 'base 'base)))
           (k1 (cons graph (cons 'batch (.call self .pipeline-key)))))
       (when (or force? (not (concurrent-table-ref +poo-staged-lib-cache+ k0 #f)))
         (let ((rc0 (%invoke-gpu-prog-load-library! graph +msl-lib-slot-base+ (.call self .emit-base-msl))))
           (unless (= rc0 0)
             (error "GraphKernelPipelineBase..stage-libraries!: base library failed" rc0))
           (concurrent-table-set! +poo-staged-lib-cache+ k0 #t)))
       (when (or force? (not (concurrent-table-ref +poo-staged-lib-cache+ k1 #f)))
         (let ((rc1 (%invoke-gpu-prog-load-library! graph +msl-lib-slot-batch+ (.call self .emit-batch-msl))))
           (unless (= rc1 0)
             (error "GraphKernelPipelineBase..stage-libraries!: batch library failed" rc1))
           (concurrent-table-set! +poo-staged-lib-cache+ k1 #t)))
       #t))

  .stage-amx!:
   (lambda (graph (only-dtypes #f))
     (let ((tgt-sym   (string->symbol (.@ self target-id)))
           (qsyms     (map string->symbol (.@ self amx-qsyms)))
           (matrix    (.call self .amx-slot-matrix))
           (installed 0))
       (for-each
         (lambda (qsym)
           (let ((tt (graph-quant-sym->ggml-type qsym)))
             (when (or (not only-dtypes) (memv tt only-dtypes))
               (for-each
                 (lambda (entry)
                   (let* ((slot (car entry))
                          (fn   (cadr entry))
                          (bm   (caddr entry))
                          (key  (list graph slot tt tgt-sym bm)))
                     (unless (concurrent-table-ref +poo-staged-amx-cache+ key #f)
                       (let* ((k  (fn qsym bm tgt-sym))
                              (rc (%invoke-gpu-prog-register-amx-pso!
                                    graph slot tt
                                    (staged-msl-kernel-msl-source k)
                                    (staged-msl-kernel-fn-name k))))
                         (when (= rc 0)
                           (concurrent-table-set! +poo-staged-amx-cache+ key (staged-msl-kernel-digest-hex k))
                           (set! installed (+ installed 1)))))))
                 matrix))))
         qsyms)
       installed))

  .stage-all!:
   (lambda (graph (force? #f) (only-dtypes #f))
     (.call self .stage-libraries! graph force?)
     (.call self .stage-amx! graph only-dtypes)))

;; -------------------------------------------------------------------------
;; Declarative Wait-Free CAS COW JSON Profile Registry
;; -------------------------------------------------------------------------
(def +graph-pipeline-profile-registry-box+ (make-atomic-box (make-hash-table)))

(def (register-graph-pipeline-profile! proto)
  (validate GraphKernelPipelineContract proto)
  (force-object proto)
  (let ((pname (.@ proto name)))
    (let retry ()
      (let* ((cur (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire)))
             (nxt (hash-copy cur)))
        (hash-put! nxt pname proto)
        (if (eq? (atomic-box-compare-and-swap! +graph-pipeline-profile-registry-box+ cur nxt
                                               (memory-order acquire-release))
                 cur)
          proto
          (retry))))))

(def (register-graph-pipeline-json-file! json-path (base-proto GraphKernelPipelineBase.) (dir "."))
  (let* ((layer (json-proto-at GraphKernelPipelineContract json-path dir))
         (proto (.+ base-proto layer)))
    (register-graph-pipeline-profile! proto)))

(def (registered-graph-pipeline-profiles)
  (hash-keys (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire))))

(def (graph-pipeline-override (base-proto : :t) (json-str : :string))
  (let ((proto (.+ base-proto (json-proto-text GraphKernelPipelineContract json-str))))
    (force-object proto)
    proto))

;; Built-in capability-driven delta JSON profiles (zero numeric device names in filenames or code!)
(register-graph-pipeline-profile! GraphKernelPipelineBase.)
(register-graph-pipeline-profile!
  (.+ GraphKernelPipelineBase. (json-proto GraphKernelPipelineContract "../../profiles/dense-amx.json")))
(register-graph-pipeline-profile!
  (.+ GraphKernelPipelineBase. (json-proto GraphKernelPipelineContract "../../profiles/recurrent-ssm.json")))

(def (resolve-graph-pipeline-profile name-or-path)
  (cond
   ((or (not name-or-path) (string=? name-or-path "") (string=? name-or-path "default"))
    GraphKernelPipelineBase.)
   ((hash-get (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire))
              name-or-path) => values)
   ((host-storage-file-exists? name-or-path)
    (register-graph-pipeline-json-file! name-or-path GraphKernelPipelineBase. "."))
   (else
    (error "resolve-graph-pipeline-profile: unknown profile or missing JSON file"
           name-or-path (registered-graph-pipeline-profiles)))))

;; Declarative active pipeline profile parameter (defaults to `GraphKernelPipelineBase.`).
(def *active-graph-pipeline-profile*
  (make-parameter #f))

(def (active-graph-pipeline-profile)
  (let ((p (*active-graph-pipeline-profile*)))
    (cond
     ((not p) GraphKernelPipelineBase.)
     ((string? p) (resolve-graph-pipeline-profile p))
     (else p))))
