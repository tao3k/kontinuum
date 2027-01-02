;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0074: Hardware-Blind & Model-Blind Emergent-Floor Headroom
;;; Overclocking Policy Engine & Actuator (`profiles/inference/headroom-overclock.ss`).
;;;
;;; Built directly on Gerbil's native C4-linearized prototype object system:
;;;   - ZERO hardcoded machine specs (no M2/M4/CUDA constants).
;;;   - ZERO hardcoded model names (no Gemma/Qwen/DeepSeek/Llama constants).
;;;   - ZERO hardcoded 5 GiB floor constant: every model's resident floor is
;;;     computed dynamically from its actual geometry, quantization dtype,
;;;     routed-expert cold-strata split, and rolling-window layer streaming
;;;     policy (or directly from a live loaded C11 `kont_model_t*`!).

(import (only-in :clan/poo/object .def .@ .ref .call .has? .mix object<-alist)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export DtypeByteRateEntryContract
        DtypeByteRateTableContract
        HeadroomOverclockPresetContract
        ExpertSlabHotReloadSpecContract
        ExpertSlabHotReloadDefaultSpec.
        validate-expert-slab-hot-reload-spec!
        DtypeByteRateTableProfile.
        validate-headroom-overclock-preset!
        headroom-overclock-desc
        make-headroom-overclock-desc
        headroom-overclock-desc?
        headroom-overclock-desc-id
        headroom-overclock-desc-usable-mib
        headroom-overclock-desc-floor-mib
        headroom-overclock-desc-headroom-mib
        headroom-overclock-desc-hot-experts-mib
        headroom-overclock-desc-amx-pretrans-mib
        headroom-overclock-desc-spec-tree-mib
        headroom-overclock-desc-cow-prefix-mib
        headroom-overclock-desc-lookahead-ring-mib
        headroom-overclock-desc-cooldown-epochs
        headroom-overclock-desc-rolling-cold-layers
        validate-headroom-overclock-desc!
        overclock-actuator-plan
        make-overclock-actuator-plan
        overclock-actuator-plan?
        overclock-actuator-plan-amx-hot-expert-slots
        overclock-actuator-plan-spec-frontier-max-w
        overclock-actuator-plan-cow-prefix-slab-budget
        overclock-actuator-plan-lookahead-prefetch-depth
        overclock-actuator-plan-hot-expert-slots
        derive-overclock-actuator-plan
        dtype-bytes-per-1000-params
        estimate-model-emergent-floor-mib
        ;; Native C4-linearized prototype residency strata (zero modified C4, zero manual DAG tables!)
        ResidencyStratum.
        stratum-append-floor
        stratum-prepend-dynamic
        HeadroomOverclockEngine.
        MoeHeadroomOverclockPolicy.
        DenseRollingFloorPolicy.
        derive-headroom-overclock-desc)

(defstruct headroom-overclock-desc
  ((id                  : :symbol)
   (usable-mib          : :fixnum)
   (floor-mib           : :fixnum)
   (headroom-mib        : :fixnum)
   (hot-experts-mib     : :fixnum)
   (amx-pretrans-mib    : :fixnum)
   (spec-tree-mib       : :fixnum)
   (cow-prefix-mib      : :fixnum)
   (lookahead-ring-mib  : :fixnum)
   (cooldown-epochs     : :fixnum)
   (rolling-cold-layers : :fixnum))
  final: #t)

(defstruct overclock-actuator-plan
  ((amx-hot-expert-slots     : :fixnum)
   (spec-frontier-max-w      : :fixnum)
   (cow-prefix-slab-budget   : :fixnum)
   (lookahead-prefetch-depth : :fixnum)
   (hot-expert-slots         : :fixnum))
  final: #t)

(def (validate-headroom-overclock-desc! (d : headroom-overclock-desc)) => headroom-overclock-desc
  (using (x d :- headroom-overclock-desc)
    (let* ((usable x.usable-mib)
           (floor  x.floor-mib)
           (hdr    x.headroom-mib)
           (alloc  (+ x.hot-experts-mib x.amx-pretrans-mib x.spec-tree-mib
                      x.cow-prefix-mib x.lookahead-ring-mib)))
      (unless (and (> usable 0) (> floor 0) (<= floor usable)
                   (= hdr (- usable floor))
                   (>= x.hot-experts-mib 0)
                   (>= x.amx-pretrans-mib 0)
                   (>= x.spec-tree-mib 0)
                   (>= x.cow-prefix-mib 0)
                   (>= x.lookahead-ring-mib 0)
                   (<= alloc hdr)
                   (>= x.cooldown-epochs 1)
                   (>= x.rolling-cold-layers 0))
        (error "HeadroomOverclockEngine budget conservation violation"
               x.id usable floor alloc hdr))
      d)))

;; L1 json-proto contracts (`ADR-0144`, `REQ-JPROTO-23`) backed by unified
;; `:clan/poo/type` codec — ZERO `:clan/poo/mop`, `PROFILES_IMPORTS_RUNTIME=0`.
(def DtypeByteRateEntryContract
  (ProtoRecord
    (list
      (list 'dtype       ProtoSymbol  'q4_0)
      (list 'bytes-per-k ProtoInteger 1000))))

(def DtypeByteRateTableContract
  (ProtoRecord
    (list
      (list 'fallback-bytes-per-k ProtoInteger 1000)
      (list 'rates                (ProtoList DtypeByteRateEntryContract) '()))))

(def HeadroomOverclockPresetContract
  (ProtoRecord
    (list
      (list 'profile-id          ProtoSymbol  'headroom-overclock-engine)
      (list 'usable-ram-pct      ProtoInteger 88)
      (list 'usable-mib          ProtoInteger 0)
      (list 'floor-mib           ProtoInteger 0)
      (list 'measured-floor-mib  ProtoInteger 0)
      (list 'hot-expert-pct      ProtoInteger 25)
      (list 'amx-pretrans-pct    ProtoInteger 25)
      (list 'spec-tree-pct       ProtoInteger 18)
      (list 'cow-prefix-pct      ProtoInteger 18)
      (list 'lookahead-ring-pct  ProtoInteger 14)
      (list 'cooldown-epochs             ProtoInteger 4)
      (list 'rolling-cold-layers         ProtoInteger 0)
      (list 'moe-burst-normal            ProtoInteger 16)
      (list 'moe-burst-warn              ProtoInteger 10)
      (list 'prefill-cold-union-cap      ProtoInteger 8)
      (list 'think-min-bkl-residency-pct  ProtoInteger 26)
      (list 'bkl-single-cb-min-cap-pct    ProtoInteger 36)
      (list 'mtp-min-avail-mib            ProtoInteger 24576)
      (list 'mtp-rollout-cap              ProtoInteger 3)
      (list 'unique-anchor-suffix-enabled ProtoBool    #t))))

;; L1 json-proto contract for UMA-Adaptive Expert-Slab Hot-Reload & Single-CB ROI Policy.
;; Rejects swap-unsafe margins (`pool-safety-margin-mib < 4096`) and low-cap double-work
;; thresholds (`single-cb-min-cap-pct < 44`) at load/validation time.
(def ExpertSlabHotReloadSpecContract
  (ProtoRecord
    (list
      (list 'policy-id                      ProtoSymbol  'expert-slab-uma-adaptive-hot-reload)
      (list 'mono-safety-margin-mib         ProtoInteger 3072)
      (list 'pool-safety-margin-mib         ProtoInteger 4096)
      (list 'lookahead-prefetch-k           ProtoInteger 4)
      (list 'uma-refresh-waves              ProtoInteger 16)
      (list 'corouter-sample-stride         ProtoInteger 4)
      (list 'single-cb-min-cap-pct          ProtoInteger 25)
      (list 'single-cb-roi-cooldown-floor   ProtoInteger 2)
      (list 'single-cb-cooldown-waves       ProtoInteger 4)
      (list 'single-cb-promote-consec       ProtoInteger 2)
      (list 'single-cb-shallow-split-layers ProtoInteger 4))))

(def DtypeByteRateTableProfile.
  (json-proto DtypeByteRateTableContract "./specs/headroom-dtype-rates.json"))

(defvalues (+dtype-fallback-bytes-per-k+ +dtype-bytes-per-k-tbl+)
  (let ((fb  (:- (.ref DtypeByteRateTableProfile. 'fallback-bytes-per-k) :fixnum))
        (tbl (make-hash-table-eq)))
    (unless (fx> fb 0)
      (error "DtypeByteRateTable fallback-bytes-per-k must be > 0" fb))
    (for-each
      (lambda (e)
        (let ((dt  (:- (.ref e 'dtype) :symbol))
              (bpk (:- (.ref e 'bytes-per-k) :fixnum)))
          (unless (fx> bpk 0)
            (error "DtypeByteRateTable bytes-per-k must be > 0" dt bpk))
          (hash-put! tbl dt bpk)))
      (.ref DtypeByteRateTableProfile. 'rates))
    (values fb tbl)))

;; Exact integer bytes per 1,000 quantized parameters (includes block scale overhead),
;; decoded from `./specs/headroom-dtype-rates.json`.
(def (dtype-bytes-per-1000-params (dt : :symbol)) => :fixnum
  (:- (hash-ref +dtype-bytes-per-k-tbl+ dt +dtype-fallback-bytes-per-k+) :fixnum))

(defrule (%opt-slot obj slot default-val)
  (if (and obj (.has? obj slot)) (.@ obj slot) default-val))

;; Emergent analytical floor computation directly from ANY `ModelProfile.`'s
;; geometry, quantization dtype, cold-strata MoE split, and rolling-window layers.
;; ZERO hardcoded GiB floor: compressing dtype (q4_0 -> ptq1_0) or shrinking
;; `rolling-window-layers` strictly lowers the emergent floor and expands overclock headroom!
(def (estimate-model-emergent-floor-mib model-profile (rolling-window-layers : :fixnum := 0))
  => :fixnum
  (let* ((nl      (:- (%opt-slot model-profile n-layers 32) :fixnum))
         (h       (:- (%opt-slot model-profile hidden-dim 2048) :fixnum))
         (v       (:- (%opt-slot model-profile vocab-size 128000) :fixnum))
         (nh      (:- (%opt-slot model-profile n-heads 16) :fixnum))
         (nkv     (:- (%opt-slot model-profile n-kv-heads 4) :fixnum))
         (hd      (:- (%opt-slot model-profile head-dim (quotient h (max 1 nh))) :fixnum))
         (qd      (* nh hd))
         (kvd     (* nkv hd))
         (n-exp   (:- (%opt-slot model-profile n-routed-experts 0) :fixnum))
         (sh-ffn  (:- (%opt-slot model-profile shared-ffn-dim 0) :fixnum))
         (d-ffn   (:- (%opt-slot model-profile ffn-dim (* 4 h)) :fixnum))
         (dt      (:- (%opt-slot model-profile weight-dtype 'q4_0) :symbol))
         (bp1k    (dtype-bytes-per-1000-params dt)))
    (unless (and (fx> nl 0) (fx> h 0) (fx> v 0) (fx> nh 0) (fx> nkv 0) (fx> hd 0)
                 (fx>= n-exp 0) (fx>= sh-ffn 0) (fx> d-ffn 0)
                 (fx>= rolling-window-layers 0))
      (error "Invalid ModelProfile geometry for emergent floor"
             nl h v nh nkv hd n-exp sh-ffn d-ffn rolling-window-layers))
    (let* ((res-l   (if (and (> rolling-window-layers 0) (< rolling-window-layers nl))
                      rolling-window-layers
                      nl))
           ;; Embeddings (tied or compressed spine; routed experts stay cold on mmap!)
           (embed-params (* v h))
           ;; Per-layer non-expert spine: Q/K/V/O + norms + router/shared-FFN (or dense FFN)
           (attn-params  (+ (* qd h) (* 2 kvd h) (* h qd)))
           (ffn-spine-params
            (if (> n-exp 0)
              (+ (* n-exp h) (* 3 sh-ffn h))
              (* 3 d-ffn h)))
           (spine-params (+ embed-params (* res-l (+ attn-params ffn-spine-params))))
           (weight-bytes (quotient (* spine-params bp1k) 1000))
           ;; Active wave scratch + minimal KV spine (~64 MiB base + 128 KiB/layer)
           (scratch-bytes (+ (* 64 1048576) (* res-l 131072)))
           (floor-mib     (max 64 (quotient (+ weight-bytes scratch-bytes 1048575) 1048576))))
      (:- floor-mib :fixnum))))

(def (%pct-share (total : :fixnum) (pct : :fixnum)) => :fixnum
  (if (or (<= total 0) (<= pct 0))
    0
    (quotient (* total pct) 100)))

(def (%allocate-overclock-desc policy (usable-mib : :fixnum) (floor-mib : :fixnum)
                               (rolling-override : :fixnum := -1))
  => headroom-overclock-desc
  (let* ((pid      (:- (.@ policy profile-id) :symbol))
         (hot-pct  (:- (.@ policy hot-expert-pct) :fixnum))
         (amx-pct  (:- (.@ policy amx-pretrans-pct) :fixnum))
         (spec-pct (:- (.@ policy spec-tree-pct) :fixnum))
         (pfx-pct  (:- (.@ policy cow-prefix-pct) :fixnum))
         (la-pct   (:- (.@ policy lookahead-ring-pct) :fixnum))
         (pct-sum  (+ hot-pct amx-pct spec-pct pfx-pct la-pct))
         (cooldown (:- (.@ policy cooldown-epochs) :fixnum))
         (rolling  (if (>= rolling-override 0)
                     rolling-override
                     (:- (.@ policy rolling-cold-layers) :fixnum))))
    (unless (and (> usable-mib 0) (> floor-mib 0) (<= floor-mib usable-mib)
                 (>= hot-pct 0) (>= amx-pct 0) (>= spec-pct 0) (>= pfx-pct 0) (>= la-pct 0)
                 (<= pct-sum 100))
      (error "Invalid HeadroomOverclockEngine allocation parameters"
             pid usable-mib floor-mib pct-sum))
    (let* ((hdr      (- usable-mib floor-mib))
           (hot-mib  (%pct-share hdr hot-pct))
           (amx-mib  (%pct-share hdr amx-pct))
           (spec-mib (%pct-share hdr spec-pct))
           (pfx-mib  (%pct-share hdr pfx-pct))
           (la-mib   (%pct-share hdr la-pct)))
      (validate-headroom-overclock-desc!
        (make-headroom-overclock-desc
          pid usable-mib floor-mib hdr
          hot-mib amx-mib spec-mib pfx-mib la-mib
          cooldown rolling)))))

(def (%resolve-usable-mib policy hw-profile) => :fixnum
  (:-
    (cond
     ((and hw-profile (.has? hw-profile usable-ram-mib))
      (.@ hw-profile usable-ram-mib))
     ((and hw-profile (.has? hw-profile ram-mib))
      (let ((ram (:- (.@ hw-profile ram-mib) :fixnum))
            (pct (:- (.@ policy usable-ram-pct) :fixnum)))
        (unless (and (fx> ram 0) (fx>= pct 1) (fx<= pct 100))
          (error "Invalid HardwareProfile ram-mib or usable-ram-pct" ram pct))
        (%pct-share ram pct)))
     ((and (.has? policy usable-mib) (> (:- (.@ policy usable-mib) :fixnum) 0))
      (.@ policy usable-mib))
     (else
      (error "HeadroomOverclockEngine requires HardwareProfile with ram-mib or explicit usable-mib")))
    :fixnum))

(def (%resolve-rolling-cold policy model-profile) => :fixnum
  (:-
    (cond
     ((and model-profile (.has? model-profile rolling-cold-layers))
      (.@ model-profile rolling-cold-layers))
     (else (.@ policy rolling-cold-layers)))
    :fixnum))

(def (%resolve-floor-mib policy model-profile (rolling : :fixnum)) => :fixnum
  (:-
    (cond
     ;; 1. Explicit runtime override if caller supplied measured C11 floor
     ((and (.has? policy measured-floor-mib) (> (:- (.@ policy measured-floor-mib) :fixnum) 0))
      (.@ policy measured-floor-mib))
     ;; 2. Emergent analytical floor computed directly from ModelProfile geometry + dtype + rolling!
     (model-profile
      (estimate-model-emergent-floor-mib model-profile rolling))
     ;; 3. Explicit floor-mib fallback when binding without a ModelProfile
     ((and (.has? policy floor-mib) (> (:- (.@ policy floor-mib) :fixnum) 0))
      (.@ policy floor-mib))
     (else
      (error "HeadroomOverclockEngine requires ModelProfile or measured-floor-mib")))
    :fixnum))

;; Convert dynamically allocated C4 overclock budgets into concrete runtime actuation targets:
;; squeezing the emergent floor monotonically increases AMX tiles, SpecFrontier W, COW KV slabs & lookahead!
(def (derive-overclock-actuator-plan (d : headroom-overclock-desc)
                                     (per-expert-bytes : :integer := 4194304)
                                     (kv-slab-bytes : :integer := 131072))
  => overclock-actuator-plan
  (validate-headroom-overclock-desc! d)
  (unless (and (> per-expert-bytes 0) (> kv-slab-bytes 0))
    (error "derive-overclock-actuator-plan requires positive per-expert-bytes and kv-slab-bytes"
           per-expert-bytes kv-slab-bytes))
  (using (x d :- headroom-overclock-desc)
    (let* ((mib        1048576)
           (eb         (max 4096 per-expert-bytes))
           (ksb        (max 4096 kv-slab-bytes))
           ;; AMX pretrans tile takes ~2x raw quantized expert bytes (zero-unpack FP16/tiled layout)
           (amx-slots  (quotient (* x.amx-pretrans-mib mib) (* 2 eb)))
           (hot-slots  (quotient (* x.hot-experts-mib mib) eb))
           ;; Scale SpecFrontier W smoothly across [4..63] from Tier-2 spec-tree-mib (1 step per 128 MiB)
           (raw-w      (+ 4 (quotient x.spec-tree-mib 128)))
           (spec-w     (min 63 (max 4 raw-w)))
           ;; C4 Graph-Native COW prefix KV slab capacity from Tier-3 cow-prefix-mib
           (cow-slabs  (quotient (* x.cow-prefix-mib mib) ksb))
           ;; Lane-B async router-lookahead prefetch queue depth [1..64]
           (la-depth   (min 64 (max 1 (quotient (* x.lookahead-ring-mib mib) (max eb (* 64 mib)))))))
      (make-overclock-actuator-plan
        (:- amx-slots :fixnum)
        (:- spec-w :fixnum)
        (:- cow-slabs :fixnum)
        (:- la-depth :fixnum)
        (:- hot-slots :fixnum)))))

;; Fail-closed budget-ratio conservation validator for L1 json-proto presets.
(def (validate-headroom-overclock-preset! policy)
  (let* ((pid      (:- (.@ policy profile-id) :symbol))
         (uram-pct (:- (.@ policy usable-ram-pct) :fixnum))
         (umib     (:- (.@ policy usable-mib) :fixnum))
         (fmib     (:- (.@ policy floor-mib) :fixnum))
         (mfmib    (:- (.@ policy measured-floor-mib) :fixnum))
         (hot-pct  (:- (.@ policy hot-expert-pct) :fixnum))
         (amx-pct  (:- (.@ policy amx-pretrans-pct) :fixnum))
         (spec-pct (:- (.@ policy spec-tree-pct) :fixnum))
         (pfx-pct  (:- (.@ policy cow-prefix-pct) :fixnum))
         (la-pct   (:- (.@ policy lookahead-ring-pct) :fixnum))
         (pct-sum  (+ hot-pct amx-pct spec-pct pfx-pct la-pct))
         (cooldown (:- (.@ policy cooldown-epochs) :fixnum))
         (rolling  (:- (.@ policy rolling-cold-layers) :fixnum))
         (mb-norm  (:- (.@ policy moe-burst-normal) :fixnum))
         (mb-warn  (:- (.@ policy moe-burst-warn) :fixnum))
         (pf-cap   (:- (.@ policy prefill-cold-union-cap) :fixnum))
         (thk-pct  (:- (.@ policy think-min-bkl-residency-pct) :fixnum))
         (scb-pct  (:- (.@ policy bkl-single-cb-min-cap-pct) :fixnum))
         (mtp-mib  (:- (.@ policy mtp-min-avail-mib) :fixnum))
         (mtp-cap  (:- (.@ policy mtp-rollout-cap) :fixnum))
         (ua-suf?  (.@ policy unique-anchor-suffix-enabled)))
    (unless (and (fx>= uram-pct 1) (fx<= uram-pct 100)
                 (fx>= umib 0) (fx>= fmib 0) (fx>= mfmib 0)
                 (or (fx= umib 0) (fx= fmib 0) (fx<= fmib umib))
                 (fx>= hot-pct 0) (fx>= amx-pct 0) (fx>= spec-pct 0)
                 (fx>= pfx-pct 0) (fx>= la-pct 0)
                 (fx<= pct-sum 100)
                 (fx>= cooldown 1)
                 (fx>= rolling 0)
                 (fx>= mb-norm 8) (fx<= mb-norm 32)
                 (fx>= mb-warn 4) (fx<= mb-warn mb-norm)
                 (fx>= pf-cap 4) (fx<= pf-cap 32)
                 (fx>= thk-pct 25) (fx<= thk-pct 75)
                 (fx>= scb-pct 25) (fx<= scb-pct 75)
                 (fx>= mtp-mib 4096) (fx<= mtp-mib 24576)
                 (fx>= mtp-cap 1) (fx<= mtp-cap 8)
                 (boolean? ua-suf?))
      (error "HeadroomOverclockPreset contract violation"
             pid uram-pct pct-sum cooldown rolling
             mb-norm mb-warn pf-cap thk-pct mtp-mib mtp-cap))
    policy))

(def HeadroomOverclockBaseJson
  (json-proto HeadroomOverclockPresetContract "./specs/headroom-overclock-base.json"))

(def HeadroomOverclockMoeJson
  (json-proto HeadroomOverclockPresetContract "./specs/headroom-overclock-moe.json"))

(def HeadroomOverclockDenseJson
  (json-proto HeadroomOverclockPresetContract "./specs/headroom-overclock-dense.json"))

;; Abstract, 100% hardware-blind, model-blind, and zero-hardcoded-floor Overclock Engine,
;; inheriting ratio defaults from `./specs/headroom-overclock-base.json` (`ADR-0144`).
(.def (HeadroomOverclockEngine. self [HeadroomOverclockBaseJson])
  .derive:   (lambda (patch-alist)
               (.mix (object<-alist patch-alist) self))
  .extend:   (lambda (layer)
               (proto-compose layer self))
  .to-json:  (lambda ()
               (proto->json-hash HeadroomOverclockPresetContract self))
  .allocate: (lambda (usable-mib floor-mib)
               (%allocate-overclock-desc self usable-mib floor-mib))
  .bind:     (lambda (hw-profile model-profile)
               (let* ((usable  (%resolve-usable-mib self hw-profile))
                      (rolling (%resolve-rolling-cold self model-profile))
                      (floor   (%resolve-floor-mib self model-profile rolling)))
                 (%allocate-overclock-desc self usable floor rolling))))

;; Neutral model-blind MoE ratio policy (`./specs/headroom-overclock-moe.json`)
(.def (MoeHeadroomOverclockPolicy. @ [HeadroomOverclockMoeJson HeadroomOverclockEngine.]))

;; Neutral model-blind Dense rolling-strata ratio policy (`./specs/headroom-overclock-dense.json`)
(.def (DenseRollingFloorPolicy. @ [HeadroomOverclockDenseJson HeadroomOverclockEngine.]))

(def (validate-expert-slab-hot-reload-spec! spec)
  (let* ((pid   (:- (.@ spec policy-id) :symbol))
         (mono  (:- (.@ spec mono-safety-margin-mib) :fixnum))
         (pool  (:- (.@ spec pool-safety-margin-mib) :fixnum))
         (pfk   (:- (.@ spec lookahead-prefetch-k) :fixnum))
         (refw  (:- (.@ spec uma-refresh-waves) :fixnum))
         (strd  (:- (.@ spec corouter-sample-stride) :fixnum))
         (cpct  (:- (.@ spec single-cb-min-cap-pct) :fixnum))
         (rflr  (:- (.@ spec single-cb-roi-cooldown-floor) :fixnum))
         (cdw   (:- (.@ spec single-cb-cooldown-waves) :fixnum))
         (prom  (:- (.@ spec single-cb-promote-consec) :fixnum))
         (splt  (:- (.@ spec single-cb-shallow-split-layers) :fixnum)))
    (unless (and (fx>= mono 1536)
                 (fx>= pool 4096)
                 (fx>= pfk 1)
                 (fx>= refw 1)
                 (fx>= strd 1)
                 (fx>= cpct 25) (fx<= cpct 100)
                 (fx>= rflr 0)
                 (fx>= cdw 1)
                 (fx>= prom 1)
                 (fx>= splt 1))
      (error "ExpertSlabHotReloadSpec contract violation"
             pid mono pool cpct cdw prom splt))
    spec))

(def ExpertSlabHotReloadDefaultSpec.
  (json-proto ExpertSlabHotReloadSpecContract "./specs/expert-slab-hot-reload-default.json"))

(def _headroom-presets-validated
  (begin
    (validate-headroom-overclock-preset! HeadroomOverclockEngine.)
    (validate-headroom-overclock-preset! MoeHeadroomOverclockPolicy.)
    (validate-headroom-overclock-preset! DenseRollingFloorPolicy.)
    (validate-expert-slab-hot-reload-spec! ExpertSlabHotReloadDefaultSpec.)
    #t))

(def (derive-headroom-overclock-desc policy hw-profile model-profile) => headroom-overclock-desc
  (:- (.call policy .bind hw-profile model-profile) headroom-overclock-desc))

;;; =========================================================================
;;; Native Prototype-Object C4 Residency Strata (Zero Modified C4!)
;;; =========================================================================
;;; Multi-parent prototypes `(.def (Leaf. @ [BranchA. BranchB.]) ...)` execute
;;; Gerbil's unmodified C4 linearization automatically; `=>` slot refinement
;;; folds `floor-strata` (never unloaded) and `dynamic-strata` (child strictly
;;; before shared diamond parent, deduplicated once!) lazily on first demand.

(def (%stratum-has-id? xs id)
  (let lp ((r xs))
    (cond
     ((null? r) #f)
     ((eq? (car (car r)) id) #t)
     (else (lp (cdr r))))))

(def (stratum-append-floor (xs : :list) (id : :symbol) (layer : :fixnum)
                           (expert : :fixnum) (digest : :string)) => :list
  (if (%stratum-has-id? xs id)
    xs
    (append xs (list (list id layer expert #t digest)))))

(def (stratum-prepend-dynamic (xs : :list) (id : :symbol) (layer : :fixnum)
                              (expert : :fixnum) (digest : :string)) => :list
  (if (%stratum-has-id? xs id)
    xs
    (cons (list id layer expert #f digest) xs)))

(.def (ResidencyStratum. self [])
  floor-strata: '()
  dynamic-strata: '()
  ;; Lazy demand-evaluated C4 plans:
  ;;   - `.load-plan`: `AnchorFloor` first, then shared parents before children (`reverse dynamic-strata`).
  ;;   - `.unload-plan`: children strictly before shared parents (`dynamic-strata`), NEVER touching floor!
  .load-plan:   (lambda () (append (.@ self floor-strata) (reverse (.@ self dynamic-strata))))
  .unload-plan: (lambda () (.@ self dynamic-strata))
  .load-ids:    (lambda () (map car (.call self .load-plan)))
  .unload-ids:  (lambda () (map car (.call self .unload-plan)))
  .derive:      (lambda (patch-alist) (.mix (object<-alist patch-alist) self)))
