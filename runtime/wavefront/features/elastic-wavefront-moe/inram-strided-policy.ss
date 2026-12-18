;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped Declarative JSON-Prototype Policy for In-RAM Zero-Copy
;;; 1-CB Strided MoE Prefill & Zero-Rollback Decode (`AR-2, AR-3, AR-4, AR-6,
;;; AR-8, AR-9` in `runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy.ss`).
;;;
;;; Bound 1-to-1 with:
;;;   - JSON Prototype: `./specs/inram-strided-roofline-default.json`
;;;   - Lean 4 Proof:   `dev/proofs/lean/Wavefront/InRamStridedAndDflashRooflineSafety.lean`
;;;   - Quint Spec:     `dev/proofs/quint/wavefront_inram_strided_and_dflash_roofline_spec.qnt`
;;;
;;; Strictly ZERO `std/` dumping, ZERO C/FFI, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  WavefrontInRamStridedContract
  WavefrontInRamStridedPolicy.
  wavefront-inram-strided-spec-valid?
  wavefront-inram-strided-admissible?
  wavefront-inram-strided-dispatch-mode
  wavefront-strided-expert-addr
  wavefront-inram-zero-deficit-authorities
  wavefront-dflash-net-gain-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def (wavefront-inram-strided-spec-valid?
       (max-file-ram-pct : :fixnum)
       (min-pf-1cb-b : :fixnum)
       (min-ver-gg-b : :fixnum)
       (pf-chunk-tgt : :fixnum)
       (max-moe-tmp-mib : :fixnum)) => :boolean
  (and (fx>= max-file-ram-pct 40) (fx<= max-file-ram-pct 85)
       (fx>= min-pf-1cb-b 8) (fx<= min-pf-1cb-b 64)
       (fx>= min-ver-gg-b 4) (fx<= min-ver-gg-b min-pf-1cb-b)
       (fx>= pf-chunk-tgt 128) (fx<= pf-chunk-tgt 1024)
       (fx>= max-moe-tmp-mib 24) (fx<= max-moe-tmp-mib 128)))

;; `AR-2` + `AR-8`: In-RAM zero-copy strided bifurcation.
;; Strictly admits models whose total multi-shard footprint fits safely inside
;; `max-file-ram-pct`% of physical RAM (e.g. `16.4 GiB <= 70% * 32 GiB`), while
;; strictly rejecting Over-RAM models (`33.8 GiB > 70% * 32 GiB`) so Over-RAM
;; stays on the `OR-1..4` two-tier compaction path with zero swap storms.
(def (wavefront-inram-strided-admissible?
       (total-file-mib : :fixnum)
       (total-ram-mib : :fixnum)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (has-recurrent? : :boolean)
       (gg-ok? : :boolean)
       (ind-ok? : :boolean)
       (max-file-ram-pct : :fixnum := 70)) => :boolean
  (and (fx> total-file-mib 0)
       (fx> total-ram-mib 0)
       (fx> n-layers 0)
       (fx> n-experts 0)
       (fx<= n-experts 512)
       (not has-recurrent?)
       gg-ok?
       ind-ok?
       (<= (* total-file-mib 100) (* total-ram-mib max-file-ram-pct))))

;; `AR-3` + `AR-4` + `AR-9`: Select 1-CB execution regime for In-RAM strided MoE.
;;   - `B >= min-ver-gg-b` (`8..512`): 1-CB GPU Bucket-Sort + `simdgroup_matrix` Grouped GEMM
;;     (zero CPU layer syncs, zero micro-waves, saturating hardware MMA tiles).
;;   - `1 <= B < min-ver-gg-b` (`1..7`): 1-CB Indirect MoE with 100% resident `e2addr`
;;     (zero misses, zero rollbacks, zero staging copies).
(def (wavefront-inram-strided-dispatch-mode
       (inram-active? : :boolean)
       (B : :fixnum)
       (moe-tmp-ok? : :boolean)
       (min-ver-gg-b : :fixnum := 8)) => :symbol
  (cond
    ((or (not inram-active?) (fx<= B 0)) 'disabled)
    ((and (fx>= B min-ver-gg-b) moe-tmp-ok?) 'grouped-gemm-1cb)
    (else 'indirect-1cb)))

;; `AR-6`: Exact pure-Scheme 64-bit strided expert GPU address (`0` C/FFI additions).
(def (wavefront-strided-expert-addr (base-addr : :integer) (eid : :fixnum) (stride : :integer))
  (+ base-addr (* eid stride)))

;; `AR-8`: Zero memory-deficit authority conservation (`0` dynamic slab authorities
;; when In-RAM strided maps 100% of experts; `1` single authority when Over-RAM).
(def (wavefront-inram-zero-deficit-authorities (inram-active? : :boolean)) => :fixnum
  (if inram-active? 0 1))

;; `AR-1` + `AR-7`: Multi-token DFlash net-gain admission (strict `BPAT_multi < BPAT_b1`).
;; Admits block-diffusion speculation iff `acc_q10 * w_act > 1024 * (w_act + w_draft + w_kv)`.
(def (wavefront-dflash-net-gain-admissible?
       (acc-q10 : :fixnum)
       (w-act-mb : :fixnum)
       (w-draft-mb : :fixnum)
       (w-kv-mb : :fixnum)) => :boolean
  (and (fx> w-act-mb 0)
       (fx>= acc-q10 1024)
       (> (* acc-q10 w-act-mb)
          (* 1024 (+ w-act-mb (fxmax 0 w-draft-mb) (fxmax 0 w-kv-mb))))))

(def WavefrontInRamStridedContract
  (ProtoRecord
    (list
      (list 'policy-id                     ProtoSymbol  'wavefront-inram-strided-roofline)
      (list 'inram-max-file-ram-pct        ProtoInteger 70)
      (list 'min-prefill-1cb-batch         ProtoInteger 16)
      (list 'min-verify-grouped-gemm-batch ProtoInteger 8)
      (list 'prefill-chunk-target          ProtoInteger 512)
      (list 'max-moe-tmp-mib               ProtoInteger 64))))

(def WavefrontInRamStridedDefaultJson
  (json-proto WavefrontInRamStridedContract
              "./specs/inram-strided-roofline-default.json"))

(.def (WavefrontInRamStridedPolicy. @ [WavefrontInRamStridedDefaultJson]))
(force-object WavefrontInRamStridedPolicy.)

(unless (wavefront-inram-strided-spec-valid?
          (:- (.@ WavefrontInRamStridedPolicy. inram-max-file-ram-pct) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. min-prefill-1cb-batch) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. prefill-chunk-target) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. max-moe-tmp-mib) :fixnum))
  (error "WavefrontInRamStridedPolicy.: JSON spec out of Lean 4 proven bounds"))
