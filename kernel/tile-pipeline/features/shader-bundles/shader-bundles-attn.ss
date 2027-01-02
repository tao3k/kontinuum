;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Metal Shader Bundles — Group 3 (`attn`):
;;;   Attention / Flash-GQA / Lineage-GQA / d=256 Flash & Cascade families
;;;   (5 `.gen.h` headers, 50 concrete kernels).
;;; Compiled AOT Actor-Fanout shader bundle module (composable with POO prototypes).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/attn-core-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/flash-gqa-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/lineage-gqa-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/flash-gqa-wide-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/lineage-gqa-wide-ast)

(export emit-attn-bundle
        emit-flash-gqa-bundle
        emit-lineage-gqa-bundle
        emit-flash-gqa-d256-bundle
        emit-lineage-gqa-d256-bundle)

(def (emit-attn-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-rope-kv-scatter #f)        "kont_msl_rope_kv_scatter")
      (cons (stage-msl-rope-kv-scatter #t)        "kont_msl_rope_kv_scatter_f16")
      (cons (stage-msl-rope-kv-scatter-q8-0)      "kont_msl_rope_kv_scatter_q8_0")
      (cons (stage-msl-paged-cow-gqa 0)           "kont_msl_paged_cow_gqa")
      (cons (stage-msl-paged-cow-gqa 1)           "kont_msl_paged_cow_gqa_f16")
      (cons (stage-msl-paged-cow-gqa 2)           "kont_msl_paged_cow_gqa_q8_0")
      (cons (stage-msl-residual-add)              "kont_msl_residual_add")
      (cons (stage-msl-swiglu)                    "kont_msl_swiglu")
      (cons (stage-msl-residual-add-rmsnorm-0ulp) "kont_msl_residual_add_rmsnorm_0ulp")
      (cons (stage-msl-bitset-argmax)             "kont_msl_bitset_argmax")
      (cons (stage-msl-gather-rows-f32)           "kont_msl_gather_rows_f32")
      (cons (stage-msl-geglu)                     "kont_msl_geglu")
      (cons (stage-msl-scale-inplace-f32)         "kont_msl_scale_inplace_f32")
      (cons (stage-msl-softcap-inplace-f32)       "kont_msl_softcap_inplace_f32"))
    #t))

(def (emit-flash-gqa-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-flash-gqa-cow8 #f 128) "kont_msl_flash_gqa_f16_s8_d128")
      (cons (stage-msl-flash-gqa-cow8 #f 64)  "kont_msl_flash_gqa_f16_s8_d64")
      (cons (stage-msl-flash-gqa-cow8 #t 128) "kont_msl_flash_gqa_q8_s8_d128")
      (cons (stage-msl-flash-gqa-cow8 #t 64)  "kont_msl_flash_gqa_q8_s8_d64")
      (cons (stage-msl-flash-gqa-1row #f 128) "kont_msl_flash_gqa_f16_s8_1row_d128")
      (cons (stage-msl-flash-gqa-1row #f 64)  "kont_msl_flash_gqa_f16_s8_1row_d64")
      (cons (stage-msl-flash-gqa-1row #t 128)      "kont_msl_flash_gqa_q8_s8_1row_d128")
      (cons (stage-msl-flash-gqa-1row #t 64)       "kont_msl_flash_gqa_q8_s8_1row_d64")
      (cons (stage-msl-flash-gqa-s8-merge)         "kont_msl_flash_gqa_f16_s8_merge")
      (cons (stage-msl-flash-gqa-s32-0sram #f 128) "kont_msl_flash_gqa_f16_s32_0sram_d128")
      (cons (stage-msl-flash-gqa-s32-0sram #f 64)  "kont_msl_flash_gqa_f16_s32_0sram_d64")
      (cons (stage-msl-flash-gqa-s32-0sram #t 128) "kont_msl_flash_gqa_q8_s32_0sram_d128")
      (cons (stage-msl-flash-gqa-s32-0sram #t 64)  "kont_msl_flash_gqa_q8_s32_0sram_d64")
      (cons (stage-msl-flash-gqa-s32-merge)        "kont_msl_flash_gqa_f16_s32_merge"))
    #t
    '(RopeScatterParams)))

(def (emit-lineage-gqa-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-lineage-gqa #f 8 128) "kont_msl_flash_gqa_lineage_cow8_d128")
      (cons (stage-msl-lineage-gqa #f 4 128) "kont_msl_flash_gqa_lineage_cow4_d128")
      (cons (stage-msl-lineage-gqa #f 8 64)  "kont_msl_flash_gqa_lineage_cow8_d64")
      (cons (stage-msl-lineage-gqa #f 4 64)  "kont_msl_flash_gqa_lineage_cow4_d64")
      (cons (stage-msl-lineage-gqa #t 8 128) "kont_msl_flash_gqa_lineage_q8_cow8_d128")
      (cons (stage-msl-lineage-gqa #t 4 128) "kont_msl_flash_gqa_lineage_q8_cow4_d128")
      (cons (stage-msl-lineage-gqa #t 8 64)  "kont_msl_flash_gqa_lineage_q8_cow8_d64")
      (cons (stage-msl-lineage-gqa #t 4 64)  "kont_msl_flash_gqa_lineage_q8_cow4_d64"))
    #t
    '(RopeScatterParams
      "kont_flash_sg_attend_slab_reg_"
      kont_flash_load_slab_tile_f16_d128_nt256
      kont_flash_load_slab_tile_f16_d64_nt256
      kont_flash_load_slab_tile_q8_d128_nt256
      kont_flash_load_slab_tile_q8_d64_nt256)))

(def (emit-flash-gqa-d256-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-flash-gqa-d256-1row 0) "kont_msl_flash_gqa_f32_s8_1row_d256")
      (cons (stage-msl-flash-gqa-d256-1row 1) "kont_msl_flash_gqa_f16_s8_1row_d256")
      (cons (stage-msl-flash-gqa-d256-1row 2) "kont_msl_flash_gqa_q8_s8_1row_d256")
      (cons (stage-msl-flash-gqa-d256-cow4 0) "kont_msl_flash_gqa_f32_s8_cow4_d256")
      (cons (stage-msl-flash-gqa-d256-cow4 1) "kont_msl_flash_gqa_f16_s8_cow4_d256")
      (cons (stage-msl-flash-gqa-d256-cow4 2) "kont_msl_flash_gqa_q8_s8_cow4_d256")
      (cons (stage-msl-flash-gqa-d256-fa2 0)  "kont_msl_flash_gqa_f32_fa2_d256")
      (cons (stage-msl-flash-gqa-d256-fa2 1)  "kont_msl_flash_gqa_f16_fa2_d256")
      (cons (stage-msl-flash-gqa-d256-fa2 2)  "kont_msl_flash_gqa_q8_fa2_d256")
      (cons (stage-msl-flash-gqa-s8-merge-d256) "kont_msl_flash_gqa_s8_merge_d256"))
    #f))

(def (emit-lineage-gqa-d256-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-lineage-gqa-d256-cow4 0) "kont_msl_flash_gqa_lineage_f32_cow4_d256")
      (cons (stage-msl-lineage-gqa-d256-cow4 1) "kont_msl_flash_gqa_lineage_f16_cow4_d256")
      (cons (stage-msl-lineage-gqa-d256-cow4 2) "kont_msl_flash_gqa_lineage_q8_cow4_d256")
      (cons (stage-msl-cascade-super32-d256 0)  "kont_msl_flash_gqa_cascade_super32_f32_d256")
      (cons (stage-msl-cascade-super32-d256 1)  "kont_msl_flash_gqa_cascade_super32_f16_d256")
      (cons (stage-msl-cascade-super32-d256 2)  "kont_msl_flash_gqa_cascade_super32_q8_d256")
      (cons (stage-msl-cascade-priv-d256 0)     "kont_msl_flash_gqa_cascade_priv_f32_d256")
      (cons (stage-msl-cascade-priv-d256 1)     "kont_msl_flash_gqa_cascade_priv_f16_d256")
      (cons (stage-msl-cascade-priv-d256 2)     "kont_msl_flash_gqa_cascade_priv_q8_d256"))
    #t
    '("#include <metal_simdgroup_matrix>"
      RopeScatterParams
      "kont_d256_")))
