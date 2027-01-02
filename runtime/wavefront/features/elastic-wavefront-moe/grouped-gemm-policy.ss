;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
;;; Feature:   Elastic Wavefront MoE Grouped-GEMM Prefill & Batched Mode-A / PLE Cold-FPV Contract
;;;
;;; Declarative L1 JSON-Prototype contract (`specs/grouped-gemm-prefill-default.json`)
;;; bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/Wavefront/GroupedGemmPrefillSafety.lean`
;;;   - Quint:   `dev/proofs/quint/wavefront_grouped_gemm_and_ple_fpv_safety_spec.qnt`
;;;   - Attack:  `dev/proofs/attacks/wavefront-grouped-gemm-and-ple-fpv-safety-attack.json`
;;;
;;; Strictly component-scoped inside `runtime/wavefront/features/elastic-wavefront-moe/`
;;; (ZERO `std/` additions, ZERO `Chat`/`Live` naming pollution, ZERO C/FFI).

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  WavefrontGroupedGemmContract
  WavefrontGroupedGemmDefaultJson
  WavefrontGroupedGemmPolicy.
  wavefront-grouped-gemm-spec-valid?
  validate-wavefront-grouped-gemm-spec!
  wavefront-sram-tile-bytes
  wavefront-sram-tile-bounds-safe?
  wavefront-bucket-scatter-safe?
  wavefront-indirect-residency-order-safe?
  wavefront-grouped-gemm-admissible?
  wavefront-mode-a-batch-admissible?
  wavefront-ple-cold-fpv-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def WavefrontGroupedGemmContract
  (ProtoRecord
    (list
      (list 'policy-id                    ProtoSymbol  'wavefront-grouped-gemm-prefill)
      (list 'min-grouped-gemm-batch       ProtoInteger 32)
      (list 'mma-tile-bm                  ProtoInteger 32)
      (list 'mma-tile-bn                  ProtoInteger 64)
      (list 'mma-tile-bk                  ProtoInteger 32)
      (list 'sram-stride-halfs            ProtoInteger 36)
      (list 'max-sram-bytes               ProtoInteger 16384)
      (list 'max-bucket-pairs             ProtoInteger 16384)
      (list 'max-bucket-tiles             ProtoInteger 1024)
      (list 'max-wave-experts             ProtoInteger 512)
      (list 'max-abi-buffers              ProtoInteger 12)
      (list 'mode-a-batched-max-b         ProtoInteger 8)
      (list 'mode-a-bkl-min-cap-pct       ProtoInteger 40)
      (list 'mode-a-exact-min-cap-pct     ProtoInteger 75)
      (list 'mode-a-promote-consec-bkl    ProtoInteger 1)
      (list 'ple-linear-cold-fpv-enabled  ProtoBool    #t)
      (list 'ple-tree-cold-fpv-forbidden  ProtoBool    #t))))

;; Exact SRAM footprint (bytes) of 3 bank-conflict-free half buffers (`sA`, `sBg`, `sBu`):
;;   `3 * BM * stride_halfs * 2` (`3 * 32 * 36 * 2 = 6,912 B <= 16,384 B` -> 4 TGs/core).
;; Bit-identical to Lean 4 `sramTileBytes`.
(def (wavefront-sram-tile-bytes (bm : :fixnum) (stride-halfs : :fixnum)) => :fixnum
  (fx* 6 (fx* (fxmax 0 bm) (fxmax 0 stride-halfs))))

;; Bit-identical to Lean 4 `sramTileBoundsSafe` (`GG-2`).
(def (wavefront-sram-tile-bounds-safe?
       (bm : :fixnum) (bn : :fixnum) (bk : :fixnum)
       (stride-halfs : :fixnum) (max-sram-bytes : :fixnum)) => :boolean
  (and (or (fx= bm 8) (fx= bm 16) (fx= bm 32))
       (fx= bn 64)
       (fx= bk 32)
       (fx>= stride-halfs bk)
       (fx= (fxmodulo stride-halfs 4) 0)
       (fx<= (wavefront-sram-tile-bytes bm stride-halfs) max-sram-bytes)
       (fx<= max-sram-bytes 16384)))

;; Bit-identical to Lean 4 `bucketScatterSafe` (`GG-1`):
;; conservation + capacity bounds for GPU token-by-expert bucket sort & scatter.
(def (wavefront-bucket-scatter-safe?
       (total-pairs : :fixnum) (scattered-pairs : :fixnum)
       (unique-tiles : :fixnum) (n-experts : :fixnum)
       (max-pairs : :fixnum) (max-tiles : :fixnum) (max-experts : :fixnum)) => :boolean
  (and (fx>= total-pairs 0)
       (fx<= total-pairs max-pairs)
       (fx= scattered-pairs total-pairs)
       (fx>= unique-tiles 0)
       (fx<= unique-tiles max-tiles)
       (fx> n-experts 0)
       (fx<= n-experts max-experts)))

;; Bit-identical to Lean 4 `indirectResidencyOrderSafe` (`GG-5`, `[RED-NEG-GG-5]`):
;; Metal 3 `+dev-disp-use-weights+` MUST strictly precede every 64-bit `e2addr` indirect dispatch.
(def (wavefront-indirect-residency-order-safe?
       (has-use-weights? : :boolean)
       (use-weights-idx : :fixnum)
       (first-indir-idx : :fixnum)) => :boolean
  (and has-use-weights?
       (fx>= use-weights-idx 0)
       (fx< use-weights-idx first-indir-idx)))

;; Bit-identical to Lean 4 `groupedGemmAdmissible` (`GG-3`):
;; roofline + K/N alignment + ABI buffer cap gate for sliced-pointer AMX Grouped GEMM.
(def (wavefront-grouped-gemm-admissible?
       (batch : :fixnum) (top-k : :fixnum) (n-experts : :fixnum)
       (h-dim : :fixnum) (ff-e : :fixnum) (buf-count : :fixnum)
       (ind-ready? : :boolean) (psos-ready? : :boolean)
       (min-batch : :fixnum := 32)
       (max-pairs : :fixnum := 16384)
       (max-experts : :fixnum := 512)
       (max-bufs : :fixnum := 12)) => :boolean
  (and ind-ready?
       psos-ready?
       (fx>= batch min-batch)
       (fx> top-k 0)
       (fx<= (fx* batch top-k) max-pairs)
       (fx> n-experts 0)
       (fx<= n-experts max-experts)
       (fx> h-dim 0) (fx= (fxmodulo h-dim 32) 0)
       (fx> ff-e 0)  (fx= (fxmodulo ff-e 32) 0)
       (fx> buf-count 0) (fx<= buf-count max-bufs)))

;; Bit-identical to Lean 4 `modeABatchAdmissible` (`GG-4a`):
;; unlocks full-layer 1-CB Mode-A for non-recurrent `B = 1..16` (including `B = 2..8`
;; speculative verification waves with per-layer `save-x[miss-li]` direct resume).
(def (wavefront-mode-a-batch-admissible?
       (has-recurrent? : :boolean) (batch : :fixnum)
       (cap-per-layer : :fixnum) (n-experts : :fixnum)
       (floor-q16 : :fixnum) (can-split? : :boolean)
       (consec-clean : :fixnum) (promote-consec : :fixnum := 1)
       (bkl-min-pct : :fixnum := 40) (exact-min-pct : :fixnum := 75)
       (batched-max-b : :fixnum := 8)) => :boolean
  (and (not has-recurrent?)
       (fx>= batch 1) (fx<= batch 16)
       (fx> n-experts 0) (fx> cap-per-layer 0)
       (let ((req-pct
               (cond
                 ((fx> batch 1) 25)
                 ((fx<= floor-q16 39322) (fxmax 25 (fxmin 100 bkl-min-pct)))
                 (else (fxmax 50 (fxmin 100 exact-min-pct))))))
         (and (fx>= (fx* cap-per-layer 100) (fx* n-experts req-pct))
              (or (fx> batch batched-max-b)
                  (not can-split?)
                  (fx>= consec-clean
                        (if (fx<= floor-q16 39322)
                          (fxmax 1 promote-consec)
                          (fxmax 2 promote-consec))))))))

;; Bit-identical to Lean 4 `pleColdFpvAdmissible` (`GG-4b`):
;; admits linear-chain Cold-FPV (`is-tree? = #f`) on PLE models (`has-ple? = #t`),
;; while strictly forbidding branching trees (`is-tree? = #t`) when `has-rec?` or `has-ple?`.
(def (wavefront-ple-cold-fpv-admissible?
       (active-cut-len : :fixnum) (q-len : :fixnum) (draft-len : :fixnum)
       (max-seq : :fixnum) (is-tree? : :boolean)
       (has-rec? : :boolean) (has-ple? : :boolean)
       (ple-linear-enabled? : :boolean := #t)
       (ple-tree-forbidden? : :boolean := #t)) => :boolean
  (and (fx>= q-len 2)
       (fx>= draft-len 0)
       (fx<= (fx+ q-len draft-len) 64)
       (fx< (fx+ (fxmax 0 active-cut-len) (fx+ q-len draft-len)) max-seq)
       (or (not has-ple?) ple-linear-enabled?)
       (or (not is-tree?)
           (and (not has-rec?)
                (or (not has-ple?) (not ple-tree-forbidden?))))))

(def (wavefront-grouped-gemm-spec-valid? spec) => :boolean
  (let ((min-b  (:- (.@ spec min-grouped-gemm-batch) :fixnum))
        (bm     (:- (.@ spec mma-tile-bm) :fixnum))
        (bn     (:- (.@ spec mma-tile-bn) :fixnum))
        (bk     (:- (.@ spec mma-tile-bk) :fixnum))
        (str    (:- (.@ spec sram-stride-halfs) :fixnum))
        (msram  (:- (.@ spec max-sram-bytes) :fixnum))
        (mpairs (:- (.@ spec max-bucket-pairs) :fixnum))
        (mtiles (:- (.@ spec max-bucket-tiles) :fixnum))
        (mexp   (:- (.@ spec max-wave-experts) :fixnum))
        (mbufs  (:- (.@ spec max-abi-buffers) :fixnum))
        (mab    (:- (.@ spec mode-a-batched-max-b) :fixnum))
        (bklp   (:- (.@ spec mode-a-bkl-min-cap-pct) :fixnum))
        (exp    (:- (.@ spec mode-a-exact-min-cap-pct) :fixnum))
        (pcon   (:- (.@ spec mode-a-promote-consec-bkl) :fixnum))
        (ptf?   (and (.@ spec ple-tree-cold-fpv-forbidden) #t)))
    (and (fx>= min-b 16) (fx<= min-b 128)
         (wavefront-sram-tile-bounds-safe? bm bn bk str msram)
         (fx>= mpairs 1024) (fx<= mpairs 16384)
         (fx>= mtiles 128)  (fx<= mtiles 1024)
         (fx>= mexp 64)     (fx<= mexp 512)
         (fx>= mbufs 8)     (fx<= mbufs 12)
         (fx>= mab 1)       (fx<= mab 16)
         (fx>= bklp 25)     (fx<= bklp exp) (fx<= exp 100)
         (fx>= pcon 1)      (fx<= pcon 4)
         ptf?)))

(def (validate-wavefront-grouped-gemm-spec! spec)
  (unless (wavefront-grouped-gemm-spec-valid? spec)
    (error "validate-wavefront-grouped-gemm-spec!: invalid wavefront grouped-GEMM JSON contract"))
  spec)

(def WavefrontGroupedGemmDefaultJson
  (json-proto WavefrontGroupedGemmContract "./specs/grouped-gemm-prefill-default.json"))

(.def (WavefrontGroupedGemmPolicy. self [WavefrontGroupedGemmDefaultJson])
  feature-name: 'elastic-wavefront-moe/grouped-gemm-policy
  .sram-tile-bounds-safe?:
    (lambda ()
      (wavefront-sram-tile-bounds-safe?
        (:- (.@ self mma-tile-bm) :fixnum)
        (:- (.@ self mma-tile-bn) :fixnum)
        (:- (.@ self mma-tile-bk) :fixnum)
        (:- (.@ self sram-stride-halfs) :fixnum)
        (:- (.@ self max-sram-bytes) :fixnum)))
  .indirect-residency-order-safe?: wavefront-indirect-residency-order-safe?
  .grouped-gemm-admissible?:
    (lambda (B K E H ff-e bufs ind-ok? pso-ok?)
      (wavefront-grouped-gemm-admissible?
        B K E H ff-e bufs ind-ok? pso-ok?
        (:- (.@ self min-grouped-gemm-batch) :fixnum)
        (:- (.@ self max-bucket-pairs) :fixnum)
        (:- (.@ self max-wave-experts) :fixnum)
        (:- (.@ self max-abi-buffers) :fixnum)))
  .mode-a-batch-admissible?:
    (lambda (has-rec? B cap E fl can-split? consec)
      (wavefront-mode-a-batch-admissible?
        has-rec? B cap E fl can-split? consec
        (:- (.@ self mode-a-promote-consec-bkl) :fixnum)
        (:- (.@ self mode-a-bkl-min-cap-pct) :fixnum)
        (:- (.@ self mode-a-exact-min-cap-pct) :fixnum)
        (:- (.@ self mode-a-batched-max-b) :fixnum)))
  .ple-cold-fpv-admissible?:
    (lambda (cut-len q-len d-len max-seq is-tree? has-rec? has-ple?)
      (wavefront-ple-cold-fpv-admissible?
        cut-len q-len d-len max-seq is-tree? has-rec? has-ple?
        (and (.@ self ple-linear-cold-fpv-enabled) #t)
        (and (.@ self ple-tree-cold-fpv-forbidden) #t)))
  .to-json: (lambda () (proto->json-hash WavefrontGroupedGemmContract self)))

(force-object WavefrontGroupedGemmPolicy.)
(validate-wavefront-grouped-gemm-spec! WavefrontGroupedGemmPolicy.)
