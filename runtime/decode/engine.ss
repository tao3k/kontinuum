;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Model-Blind Speculative Decode Engine (`runtime/decode/engine.ss`).
;;; Multi-platform POO + `json-proto` strategies, COW strategy registry,
;;; multi-tier drafting (Suffix/MTP/Self/Tree), lossless verify/rollback,
;;; and ExecutionResidencyGovernor wave/horizon governance.

(import (only-in :clan/poo/object .def .@ .+ .call)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/std/algorithms/spec-roofline ; [LEGACY — superseded by entropy-tree-governor (54.02)]
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/platforms
                 make-cow-registry cow-registry-get cow-registry-put! cow-registry-keys platform-max-batch-cap)
        (only-in :tao3k/kontinuum/runtime/residency/features/execution-residency/governor
                 exec-residency-live-decode-wave-admit? exec-residency-live-decode-gamma)
        "types.ss"
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "device-wave-actuator.ss"
        "causal-spec.ss"
        "continuation-batch.ss"
        "shadow-draft-mtp-driver.ss")

(export
  ;; POO + json-proto Decode Strategy Prototypes & Registry
  DecodeBase.
  B1BaselineDecode.
  EntropyCascadedDecode.
  LosslessSpecDecode.
  MtpHybridDecode.
  SelfDraftDecode.      ; [LEGACY — refuted by 54.02 Maxwell's Demon Guardrail 2]
  TreeSpecDecode.
  TurboGradedKDecode.   ; [LEGACY — refuted by 54.02 Target Sanctity Guardrail 1]
  register-decode-strategy!
  register-decode-json-file!
  registered-decode-strategies
  resolve-decode-strategy
  ;; Core First Law (54.02) Shannon Predictive Entropy Governor & legacy clamp/horizon helpers
  entropy-governed-wave-width
  clamp-gamma
  next-governor-gamma
  ;; Pluggable Multi-Platform Backend & Engine Lifecycle
  (struct-out decode-backend)
  decode-backend-recurrent?
  decode-backend-update-lmhead-seeds!
  decode-backend-pruner-stats
  decode-backend-enable-certified-moe-sparse! decode-backend-disable-certified-moe-sparse! decode-backend-moe-sparse-stats
  make-actuator-decode-backend
  make-metal-graph-decode-backend
  make-decode-engine
  decode-engine?
  decode-engine-strategy
  decode-engine-attach-l2-propagator!
  decode-engine-l2-propagator
  decode-engine-attach-shadow-driver!
  decode-engine-shadow-driver
  decode-engine-reset!
  decode-engine-run!)

;; -------------------------------------------------------------------------
;; 1. POO + L1 json-proto Strategy Hierarchy (Zero-Boilerplate Extensibility)
;; -------------------------------------------------------------------------

(.def DecodeBase.
  name:               "decode-base"
  mode:               "spec-linear"
  lossless?:          #t
  max-batch:          32
  max-gamma:          15
  init-gamma:         4
  enable-suffix?:     #t
  suffix-min-n:       2
  suffix-max-n:       8
  enable-mtp?:        #f
  enable-self-draft?: #f
  self-draft-topk:    2
  enable-tree?:       #f
  tree-branch:        2
  graded-topk:        0
  expert-budget:      0
  use-ascent-causal?: #t
  use-scheme-amx?:    #t
  verify-bw-gbps:     165.0
  persistent-rpc?:    #t
  description:        "Base prototype for Kontinuum model-blind decode strategies")

(def B1BaselineJson      (json-proto DecodeStrategyContract "./strategies/b1-baseline.json"))
(def EntropyCascadedJson (json-proto DecodeStrategyContract "./strategies/entropy-cascaded.json"))
(def LosslessSpecJson    (json-proto DecodeStrategyContract "./strategies/lossless-spec.json"))
(def MtpHybridJson       (json-proto DecodeStrategyContract "./strategies/mtp-hybrid.json"))
(def SelfDraftJson       (json-proto DecodeStrategyContract "./strategies/self-draft.json"))
(def TreeSpecJson        (json-proto DecodeStrategyContract "./strategies/tree-spec.json"))
(def TurboGradedKJson    (json-proto DecodeStrategyContract "./strategies/turbo-graded-k.json"))

(.def (B1BaselineDecode.      @ [B1BaselineJson      DecodeBase.]))
(.def (EntropyCascadedDecode. @ [EntropyCascadedJson DecodeBase.]))
(.def (LosslessSpecDecode.    @ [LosslessSpecJson    DecodeBase.]))
(.def (MtpHybridDecode.       @ [MtpHybridJson       DecodeBase.]))
;; [LEGACY — Refuted by Shannon Predictive Entropy Law 54.02 Guardrail 2 / Theorem 16]
(.def (SelfDraftDecode.       @ [SelfDraftJson       DecodeBase.]))
(.def (TreeSpecDecode.        @ [TreeSpecJson        DecodeBase.]))
;; [LEGACY — Refuted by Shannon Predictive Entropy Law 54.02 Guardrail 1 (Target Sanctity)]
(.def (TurboGradedKDecode.    @ [TurboGradedKJson    DecodeBase.]))

(def +decode-strategy-registry+ (make-cow-registry))

(def (register-decode-strategy! proto)
  (validate DecodeStrategyContract proto)
  (let ((nm (.@ proto name))
        (mb (.@ proto max-batch))
        (mg (.@ proto max-gamma))
        (cap (platform-max-batch-cap)))
    (when (or (< mb 1) (> mb cap))
      (error "register-decode-strategy!: max-batch exceeds platform cap" nm mb cap))
    (when (or (< mg 0) (>= mg mb))
      (error "register-decode-strategy!: max-gamma must satisfy 0 <= max-gamma < max-batch" nm mg mb))
    (cow-registry-put! +decode-strategy-registry+ nm proto)
    proto))

(def (register-decode-json-file! json-path (base-proto DecodeBase.) (dir "."))
  (let* ((layer (json-proto-at DecodeStrategyContract json-path dir))
         (proto (.+ base-proto layer)))
    (register-decode-strategy! proto)))

(def (registered-decode-strategies)
  (cow-registry-keys +decode-strategy-registry+))

(def (resolve-decode-strategy name)
  (let ((p (cow-registry-get +decode-strategy-registry+ name #f)))
    (unless p
      (error "resolve-decode-strategy: unknown strategy" name (registered-decode-strategies)))
    p))

(for-each register-decode-strategy!
          (list B1BaselineDecode.
                EntropyCascadedDecode.
                LosslessSpecDecode.
                MtpHybridDecode.
                SelfDraftDecode.
                TreeSpecDecode.
                TurboGradedKDecode.))

;; -------------------------------------------------------------------------
;; 2. Core First Law (54.02) Shannon Predictive Entropy Wave Width Governor
;;    + Legacy Adaptive Horizon Helpers
;; -------------------------------------------------------------------------

;; Select optimal lossless speculative wave width `B*` strictly under the
;; Shannon Predictive Entropy Law (`54.02`):
;;   - High-surprisal steps (`H_t > 3.5 bits`) or Maxwell's Demon observer-cost
;;     violations gate cleanly to `B* = 1`.
;;   - Otherwise delegates directly to `entropy-governor-select-width` over the
;;     calibrated candidate node tree so every byte pays strictly for irreducible
;;     information gain (`BPAT`).
(def (entropy-governed-wave-width (gov : entropy-tree-governor)
                                  (entropy-bits : :flonum)
                                  (path-probs : :f32vector)
                                  (avail-n : :fixnum)
                                  (max-hw-b : :fixnum := 16)
                                  (obs-ratio-fn : :procedure := (lambda (_b) 0.0)))
  => :fixnum
  (entropy-width-decision-chosen-width
    (entropy-governor-select-width gov entropy-bits path-probs avail-n max-hw-b obs-ratio-fn)))

;; Mirrors `Kontinuum.DecodeEngine.clampGamma`: guarantees `1 <= B <= max-batch` and `pos + B < max-seq`.
(def (clamp-gamma (proposed : :fixnum) (max-gamma : :fixnum) (pos : :fixnum) (max-seq : :fixnum))
  (let* ((room (if (< (+ pos 2) max-seq) (- max-seq pos 2) 0))
         (hi   (min max-gamma room)))
    (cond
     ((<= hi 0) 0)
     ((< proposed 1) 1)
     ((<= proposed hi) proposed)
     (else hi))))

;; Mirrors `speculative_decode_engine.qnt::nextGovernorGamma`.
(def (next-governor-gamma (cur-gamma : :fixnum) (n-acc : :fixnum) (batch-b : :fixnum) (max-gamma : :fixnum))
  (if (<= max-gamma 0)
    0
    (let ((raw (cond
                ((= n-acc batch-b) (* (max 1 cur-gamma) 2))
                ((>= (* n-acc 2) batch-b) (+ cur-gamma 1))
                ((<= n-acc 1) 1)
                (else n-acc))))
      (min max-gamma (max 1 raw)))))

;; -------------------------------------------------------------------------
;; 3. Pluggable Model-Blind Backend & Metal Platform Adapter
;; -------------------------------------------------------------------------

;; All backend callbacks operate purely on int32 token IDs (zero model-specific logic):
;;   - step-fn:               (tok temp seed) -> (values next-tok nan-flag)
;;   - verify-batch-fn:       (toks-s32 n temp seed out-s32) -> (values n-acc nan-flag)
;;   - verify-tree-fn:        #f or (toks-s32 pars-s32 masks-u64-opt n akb temp seed out-s32) -> (values n-acc nan-flag)
;;   - set-causal-experts-fn: #f or (mask-u64-8 active? budget) -> void
;;   - mtp-draft-fn:          #f or (cur-tok max-n) -> list of draft token IDs
;;   - self-draft-fn:         #f or (cur-tok max-n topk eos-id) -> list of draft token IDs
;;   - pos-fn:                () -> current kv pos
;;   - max-seq-fn:            () -> max sequence length
;;   - eos-ids:               list of stop token IDs
(defstruct decode-backend
  (step-fn
   verify-batch-fn
   verify-tree-fn
   set-causal-experts-fn
   mtp-draft-fn
   self-draft-fn
   pos-fn
   max-seq-fn
   eos-ids)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#decode-backend)

(def +backend-recurrent-table+ (make-hash-table-eq weak-keys: #t))
(def +backend-ple-table+       (make-hash-table-eq weak-keys: #t))
(def +backend-actuator-table+  (make-hash-table-eq weak-keys: #t))

(def (decode-backend-recurrent? bk)
  (and (hash-get +backend-recurrent-table+ bk) #t))

(def (decode-backend-has-ple? bk)
  (and (hash-get +backend-ple-table+ bk) #t))

(def (decode-backend-update-lmhead-seeds! bk tok-list)
  (let ((act (hash-get +backend-actuator-table+ bk)))
    (when (and act (pair? tok-list))
      (with-catch void (lambda () (.call act .update-lmhead-seeds! tok-list))))))

(def (decode-backend-pruner-stats bk)
  (let ((act (hash-get +backend-actuator-table+ bk)))
    (and act (with-catch (lambda (_e) #f) (lambda () (.call act .pruner-stats))))))

(def (decode-backend-enable-certified-moe-sparse! bk (active-k 4) (strict-0ulp? #t))
  (let ((act (hash-get +backend-actuator-table+ bk))) (and act (with-catch (lambda (_e) #f) (lambda () (.call act .enable-certified-moe-sparse! active-k strict-0ulp?))))))
(def (decode-backend-disable-certified-moe-sparse! bk)
  (let ((act (hash-get +backend-actuator-table+ bk))) (when act (with-catch void (lambda () (.call act .disable-certified-moe-sparse!))))))
(def (decode-backend-moe-sparse-stats bk)
  (let ((act (hash-get +backend-actuator-table+ bk))) (and act (with-catch (lambda (_e) #f) (lambda () (.call act .moe-sparse-stats))))))

;; Backend-agnostic decode backend over ANY `WaveActuator.` POO adapter
;; (Apple Metal, NVIDIA CUDA, AMD ROCm, Huawei Ascend CANN, Vulkan, CPU SIMD).
(def (make-actuator-decode-backend actuator eos-ids
                                   (mtp-draft-fn #f)
                                   (kv-proto #f)
                                   (mtp-advance-fn #f)
                                   (scheduler-proto #f)
                                   (aux-thunk-box #f)
                                   (require-0ulp? #f)
                                   (profile-override #f)
                                   (draft-sl-toggle-fn #f))
  (let-values (((fwd-fn _sched-st _sched)
                (make-continuation-forward-fn
                  actuator scheduler-proto aux-thunk-box require-0ulp? profile-override)))
  (let* ((prof     (or profile-override (.@ actuator profile)))
         (pref-sn? (profile-prefer-snap-over-ro-gdn? prof))
         (inl-sn?  (and (.@ actuator inline-recur-snap?) #t))
         (has-rec? (.call actuator .has-recurrent?))
         (has-ple? (.call actuator .has-ple?))
         ;; Zero-Blit Tree-WY GDN unlocks EmmuKvBranchingTree. on GDN models without PLE!
         (kvp      (or kv-proto (if (and has-rec? has-ple?) EmmuKvLinearChain. EmmuKvBranchingTree.)))
         (emmu-st  (.call kvp .make-state (.call actuator .max-seq)))
         (meta4    (make-u32vector 4 0))
         (lin-pars (make-s32vector +emmu-kv-max-nodes+ -1))
         (cmp-fn   (lambda (plan-u8) (.call actuator .compact-kv-plan! plan-u8)))
         (spos-fn  (lambda (np) (.call actuator .set-pos! np)))
         (pos-fn   (lambda () (.call actuator .pos)))
         (mseq-fn  (lambda () (.call actuator .max-seq)))
         (hrec-fn  (lambda () has-rec?))
         (rsnp-fn  (lambda () (.call actuator .recur-snapshot!)))
         (rrst-fn  (lambda () (.call actuator .recur-restore!)))
         (rrpl-fn  (lambda (na . rest)
                     (if (pair? rest)
                       (.call actuator .recur-replay! na (car rest) (and (pair? (cdr rest)) (cadr rest)))
                       (.call actuator .recur-replay! na))))
         (rrst-rpl-raw (.@ actuator .recur-restore-and-replay!))
         (rrst-rpl-fn (and (procedure? rrst-rpl-raw)
                           (lambda (na) (.call actuator .recur-restore-and-replay! na))))
         (s32-prefix->list
           (lambda (v n)
             (let lp ((i 0) (acc '()))
               (if (>= i n) (reverse acc) (lp (+ i 1) (cons (s32vector-ref v i) acc))))))
         (raw-step (lambda (tok temp seed)
                     (let ((rc (.call actuator .step! tok (exact->inexact temp) seed meta4)))
                       (if (= rc 0)
                         (values (u32vector-ref meta4 0) (u32vector-ref meta4 1))
                         (values -1 1)))))
         (step-fn  (lambda (tok temp seed)
                     (let-values (((nxt nanf) (raw-step tok temp seed)))
                       (when (and mtp-advance-fn (>= nxt 0) (= nanf 0))
                         (mtp-advance-fn 1 0 (list nxt)))
                       (values nxt nanf)))))
    (do ((i 1 (+ i 1))) ((= i +emmu-kv-max-nodes+))
      (s32vector-set! lin-pars i (- i 1)))
    (let ((bk
    (make-decode-backend
     step-fn
     (lambda (toks-s32 n temp seed out-s32)
       (when draft-sl-toggle-fn (draft-sl-toggle-fn #f))
       (let-values (((na nanf)
                     (.call EmmuKvLinearChain. .verify-on-actuator!
                       emmu-st toks-s32 lin-pars #f n 0 (exact->inexact temp) seed out-s32 meta4
                       fwd-fn cmp-fn spos-fn pos-fn hrec-fn rsnp-fn rrst-fn rrpl-fn raw-step pref-sn? rrst-rpl-fn has-ple? inl-sn?)))
         (when (and mtp-advance-fn (> na 0) (= nanf 0))
           (mtp-advance-fn na (- na 1) (s32-prefix->list out-s32 na)))
         (values na nanf)))
     (lambda (toks-s32 pars-s32 masks-u64-opt n akb temp seed out-s32)
       (when draft-sl-toggle-fn (draft-sl-toggle-fn #f))
       (let-values (((na nanf)
                     (.call kvp .verify-on-actuator!
                       emmu-st toks-s32 pars-s32 masks-u64-opt n akb (exact->inexact temp) seed out-s32 meta4
                       fwd-fn cmp-fn spos-fn pos-fn hrec-fn rsnp-fn rrst-fn rrpl-fn raw-step pref-sn? rrst-rpl-fn has-ple? inl-sn?)))
         (when (and mtp-advance-fn (> na 0) (= nanf 0))
           (let ((lslot (let ((sl (emmu-kv-tree-state-acc-nodes emmu-st)))
                          (if (and sl (> na 0)) (u32vector-ref sl (- na 1)) (- na 1)))))
             (mtp-advance-fn na lslot (s32-prefix->list out-s32 na))))
         (values na nanf)))
     (lambda (mask-u64-8 active? budget)
       (emmu-kv-tree-set-causal-experts! emmu-st mask-u64-8 active? budget)
       0)
     mtp-draft-fn
     (lambda (cur-tok max-n topk eos-id)
       ;; Draft-only 8K shortlist guarded by dynamic-wind: target verify ALWAYS sees full V (0-ULP)!
       (if draft-sl-toggle-fn
         (dynamic-wind
           (lambda () (draft-sl-toggle-fn #t (list cur-tok)))
           (lambda ()
             (.call kvp .self-draft-on-actuator!
               emmu-st cur-tok max-n topk eos-id
               fwd-fn spos-fn pos-fn mseq-fn hrec-fn rsnp-fn rrst-fn))
           (lambda () (draft-sl-toggle-fn #f)))
         (.call kvp .self-draft-on-actuator!
           emmu-st cur-tok max-n topk eos-id
           fwd-fn spos-fn pos-fn mseq-fn hrec-fn rsnp-fn rrst-fn)))
     pos-fn
     mseq-fn
     eos-ids)))
      (when has-rec? (hash-put! +backend-recurrent-table+ bk #t))
      (when has-ple? (hash-put! +backend-ple-table+ bk #t))
      (hash-put! +backend-actuator-table+ bk actuator)
      bk))))

;; Backwards-compatible Apple Metal backend wrapper delegating to `make-actuator-decode-backend`.
(def (make-metal-graph-decode-backend graph eos-ids
                                      (mtp-draft-fn #f)
                                      (use-scheme-amx? #t)
                                      (pipeline-proto #f)
                                      (kv-proto #f)
                                      (mtp-advance-fn #f)
                                      (require-0ulp? #f)
                                      (profile UnifiedAmxProfile.)
                                      (ranked-shortlist-core #f))
  (let ((pp (cond
             ((not pipeline-proto) (active-graph-pipeline-profile))
             ((string? pipeline-proto) (resolve-graph-pipeline-profile pipeline-proto))
             (else pipeline-proto))))
    (if use-scheme-amx?
      (.call pp .stage-all! graph)
      (.call pp .stage-libraries! graph)))
  (let* ((prof (or profile UnifiedAmxProfile.))
         (act (make-metal-wave-actuator graph prof))
         (sl-toggle (and ranked-shortlist-core
                         (make-metal-draft-shortlist-toggle graph act ranked-shortlist-core))))
    (when require-0ulp?
      (with-catch void (lambda () (.call act .enable-exact-lmhead-pruner!))))
    (make-actuator-decode-backend
      act eos-ids mtp-draft-fn kv-proto mtp-advance-fn #f #f require-0ulp? prof sl-toggle)))

;; -------------------------------------------------------------------------
;; 4. Speculative Decode Engine State Machine
;; -------------------------------------------------------------------------

(defstruct %decode-engine
  (strategy
   backend
   suffix
   (gamma              : :fixnum)
   toks-in
   pars-in
   toks-out
   (suffix-miss-streak : :fixnum)
   (suffix-hits        : :fixnum)
   hot-suffix
   l2-prop)
  transparent: #t
  id: tao3k/kontinuum#decode-engine)

(def decode-engine? %decode-engine?)
(def decode-engine-strategy %decode-engine-strategy)
(def decode-engine-l2-propagator %decode-engine-l2-prop)

(def +engine-shadow-driver-table+ (make-hash-table-eq weak-keys: #t))

(def (decode-engine-attach-shadow-driver! (eng : %decode-engine) drv)
  (if drv
    (hash-put! +engine-shadow-driver-table+ eng drv)
    (hash-remove! +engine-shadow-driver-table+ eng))
  eng)

(def (decode-engine-shadow-driver (eng : %decode-engine))
  (hash-get +engine-shadow-driver-table+ eng))

(def (decode-engine-attach-l2-propagator! (eng : %decode-engine) prop)
  (set! (%decode-engine-l2-prop eng) prop)
  eng)

(def (make-decode-engine strategy-or-name (backend : decode-backend))
  (let* ((strat (if (string? strategy-or-name)
                  (resolve-decode-strategy strategy-or-name)
                  strategy-or-name)))
    (validate DecodeStrategyContract strat)
    (let* ((smin (.@ strat suffix-min-n))
           (smax (.@ strat suffix-max-n))
           (mb   (.@ strat max-batch))
           (ig   (min (.@ strat max-gamma) (max 0 (.@ strat init-gamma)))))
      (make-%decode-engine strat
                           backend
                           (make-suffix-drafter smin smax 8192)
                           ig
                           (make-s32vector (max 1 mb) 0)
                           (make-s32vector (max 1 mb) -1)
                           (make-s32vector (max 1 mb) 0)
                           0
                           0
                           (make-empty-hot-suffix 0)
                           #f))))

(def (decode-engine-reset! (eng : %decode-engine) (prompt-toks '()))
  (let ((strat (%decode-engine-strategy eng))
        (sd    (%decode-engine-suffix eng))
        (l2p   (%decode-engine-l2-prop eng)))
    (suffix-drafter-reset! sd)
    (when (pair? prompt-toks)
      (suffix-drafter-ingest-list! sd prompt-toks))
    (when l2p
      (latent-propagator-reset! l2p prompt-toks))
    (let ((sdrv (decode-engine-shadow-driver eng)))
      (when sdrv (shadow-draft-driver-reset! sdrv prompt-toks)))
    (set! (%decode-engine-gamma eng)
          (min (.@ strat max-gamma) (max 0 (.@ strat init-gamma))))
    (set! (%decode-engine-suffix-miss-streak eng) 0)
    (set! (%decode-engine-suffix-hits eng) 0)
    (set! (%decode-engine-hot-suffix eng) (make-empty-hot-suffix 0))
    eng))

(def (%eos? tok eos-ids)
  (and (pair? eos-ids) (memv tok eos-ids) #t))

;; Confidence-gated zero-regret suffix minimum n-gram floor & probe cap:
;;   - When Native MTP is attached & enabled, raise the suffix floor to `>= 4`-gram
;;     so English/prose 2-grams and 3-grams never interrupt high-accuracy MTP (`B=2..3`),
;;     while exact code/editing repeats (`>= 4`-gram) still jump immediately to wide waves!
;;   - Without Native MTP, starts at `max(smin, 3)` on a cold stream so coding/editing
;;     hits on the first 3-gram, while 2 consecutive cold misses jump to `6`-gram lockout.
(def (%effective-suffix-min-n (eng : %decode-engine))
  (let* ((strat    (%decode-engine-strategy eng))
         (bk       (%decode-engine-backend eng))
         (has-mtp? (and (.@ strat enable-mtp?) (decode-backend-mtp-draft-fn bk) #t))
         (smin     (.@ strat suffix-min-n))
         (smax     (.@ strat suffix-max-n))
         (streak   (%decode-engine-suffix-miss-streak eng))
         (cold?    (= (%decode-engine-suffix-hits eng) 0))
         (base     (cond
                     (has-mtp? (max smin 4))
                     (cold?    (max smin 3))
                     (else     smin))))
    (if (and cold? (>= streak 2))
      (min smax (max 6 (+ base (* 2 streak))))
      (min smax (+ base streak)))))

(def (%effective-suffix-cap (eng : %decode-engine) (cap-g : :fixnum))
  (let ((hits   (%decode-engine-suffix-hits eng))
        (streak (%decode-engine-suffix-miss-streak eng)))
    (cond
      ((and (= hits 0) (>= streak 1)) (min cap-g 2))
      ((or (= hits 0) (> streak 0))   (min cap-g 4))
      ((= hits 1)                     (min cap-g 8))
      (else cap-g))))

;; Returns `(values draft-list from-suffix?)`.
(def (%propose-draft (eng : %decode-engine) (cur-tok : :fixnum) (cap-gamma : :fixnum)
                     (pos : :fixnum) (mseq : :fixnum))
  (let* ((strat (%decode-engine-strategy eng))
         (bk    (%decode-engine-backend eng))
         (sd    (%decode-engine-suffix eng))
         (eos0  (if (pair? (decode-backend-eos-ids bk)) (car (decode-backend-eos-ids bk)) -1)))
    (if (<= cap-gamma 0)
      (values '() #f)
      ;; Tier-1: Confidence-gated Suffix Automaton (prompt + history + generated)
      (let* ((eff-mn (%effective-suffix-min-n eng))
             (suf-cap (%effective-suffix-cap eng cap-gamma))
             (t1 (if (.@ strat enable-suffix?)
                   (suffix-drafter-propose sd suf-cap eff-mn)
                   '())))
        (if (pair? t1)
          (values t1 #t)
          ;; Tier-2A: Native MTP layer (e.g. Qwen4 blk.40) if installed
          (let* ((mtp-fn (decode-backend-mtp-draft-fn bk))
                 (t2a (if (and (.@ strat enable-mtp?) mtp-fn)
                        (mtp-fn cur-tok cap-gamma)
                        '())))
            (if (pair? t2a)
              (values t2a #f)
              ;; Tier-2B: Reduced-K self-draft if enabled
              (let* ((sd-fn (decode-backend-self-draft-fn bk))
                     (t2b (if (and (.@ strat enable-self-draft?) sd-fn)
                            (sd-fn cur-tok (min cap-gamma 8) (.@ strat self-draft-topk) eos0)
                            '())))
                (if (pair? t2b)
                  (values t2b #f)
                  ;; Tier-2C: Zero-GPU-cost Hot Suffix Salvage (strict 0-ULP re-verified!)
                  (let* ((hs (%decode-engine-hot-suffix eng))
                         (sal (if (and (not (string=? (getenv "KONT_SALVAGE_GRAFT" "1") "0"))
                                       (pair? (hot-suffix-record-tokens hs)))
                                (salvage-graft-plan-tokens
                                  (plan-hot-suffix-graft hs pos mseq (min cap-gamma 4)
                                                         (.@ strat lossless?) #f))
                                '())))
                    (if (pair? sal)
                      (values sal #f)
                      ;; Wait-free double-buffered shadow draft head + L2 micro-propagator
                      (let* ((sdrv (decode-engine-shadow-driver eng))
                             (sh-xs (if sdrv
                                      (shadow-draft-driver-propose-spine sdrv cur-tok (min cap-gamma 4))
                                      '())))
                        (if (pair? sh-xs)
                          (values sh-xs #f)
                          (let ((l2p (%decode-engine-l2-prop eng)))
                            (values (if (and l2p (latent-propagator-state-has-prev-sketch? l2p))
                                      (latent-propagator-propose l2p (min cap-gamma 4) 0.0 0)
                                      '())
                                    #f)))))))))))))))

;; Graft a linear token chain onto root `0` inside `(toks-in, pars-in)` deduplicating shared prefix.
(def (%graft-tree-branch! toks-in pars-in cur-n cap xs)
  (let lp ((rem xs) (idx cur-n) (par 0))
    (if (or (null? rem) (>= idx cap))
      idx
      (let* ((tk (car rem))
             (hit (let scan ((j (+ par 1)))
                    (cond ((>= j idx) #f)
                          ((and (= (s32vector-ref pars-in j) par)
                                (= (s32vector-ref toks-in j) tk)) j)
                          (else (scan (+ j 1)))))))
        (if hit
          (lp (cdr rem) idx hit)
          (begin
            (s32vector-set! toks-in idx tk)
            (s32vector-set! pars-in idx par)
            (lp (cdr rem) (+ idx 1) idx)))))))

(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

;; Execute the complete verified decode loop starting from `first-tok` after prefill.
;; Calls `(on-token-fn tok)` for each verified target token in exact causal order.
;; Returns a typed `decode-telemetry` record.
(def (decode-engine-run! (eng : %decode-engine)
                         (first-tok : :fixnum)
                         prompt-toks
                         (max-tokens : :fixnum)
                         (temp 0.0)
                         (seed 42)
                         (on-token-fn #f)
                         (on-wave-end-fn #f)
                         (allow-stoch-spec? #f))
  (decode-engine-reset! eng prompt-toks)
  (let* ((t0       (%now-ms))
         (strat    (%decode-engine-strategy eng))
         (bk       (%decode-engine-backend eng))
         (sd       (%decode-engine-suffix eng))
         (eos-ids  (decode-backend-eos-ids bk))
         (step-fn   (decode-backend-step-fn bk))
         (ver-fn    (decode-backend-verify-batch-fn bk))
         (vtree-fn  (decode-backend-verify-tree-fn bk))
         (pos-fn    (decode-backend-pos-fn bk))
         (mseq-fn   (decode-backend-max-seq-fn bk))
         (max-g     (.@ strat max-gamma))
         (max-b     (.@ strat max-batch))
         (use-tree? (and (.@ strat enable-tree?) vtree-fn #t))
         (ascent?   (.@ strat use-ascent-causal?))
         (akb-pack  (+ (if (.@ strat lossless?) 0 (.@ strat graded-topk))
                       (* (if (.@ strat lossless?) 0 (.@ strat expert-budget)) 256)))
         (causal-fn (decode-backend-set-causal-experts-fn bk))
         (toks-in   (%decode-engine-toks-in eng))
         (pars-in   (%decode-engine-toks-in eng))
         (toks-out  (%decode-engine-toks-out eng))
         (stoch?    (and (> temp 1e-4) (not allow-stoch-spec?))))
    (set! pars-in (%decode-engine-pars-in eng))
    ;; Pillar 3: Wire live Temporal-Causality ASCENT expert budget into pure-Scheme EMMU-KV
    (when causal-fn
      (if (and ascent? (not (.@ strat lossless?)) (> (.@ strat expert-budget) 0))
        (let* ((bud  (.@ strat expert-budget))
               (plan (ascent-govern-decode-experts
                       '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)
                       '(0 1 2 3) '(4 5) '((0 . 8) (1 . 9)) '(0 1) '() '(0 1 8) bud)))
          (causal-fn (causal-expert-budget-plan-mask-u64-8 plan) #t bud))
        (causal-fn #f #f 0)))
    ;; Ensure first-tok is in suffix history (avoid duplicate if already tail of prompt-toks)
    (let ((last-p (let lp ((xs prompt-toks) (prev #f))
                    (if (null? xs) prev (lp (cdr xs) (car xs))))))
      (unless (and last-p (= last-p first-tok))
        (suffix-drafter-ingest! sd first-tok)))
    (let lp ((cur first-tok)
             (emitted 0)
             (waves 0)
             (d-prop 0)
             (d-acc 0)
             (full-acc 0)
             (rollbacks 0))
      (let* ((pos (pos-fn))
             (mseq (mseq-fn)))
        (if (or (>= emitted max-tokens) (>= (+ pos 1) mseq) (not (exec-residency-live-decode-wave-admit?)))
          (let* ((dt (max 0.001 (- (%now-ms) t0)))
                 (avg-a (if (> waves 0) (/ (exact->inexact emitted) (exact->inexact waves)) 0.0))
                 (tps   (/ (* (exact->inexact emitted) 1000.0) dt)))
            (make-decode-telemetry
             (.@ strat name) (.@ strat lossless?) emitted waves d-prop d-acc
             full-acc rollbacks (%decode-engine-gamma eng) avg-a dt tps))
          (let* ((rem-gen (- max-tokens emitted))
                 (eff-mg  (exec-residency-live-decode-gamma max-g))
                 (sal-en? (not (string=? (getenv "KONT_SALVAGE_GRAFT" "1") "0")))
                 (sal-len (if sal-en? (length (hot-suffix-record-tokens (%decode-engine-hot-suffix eng))) 0))
                 (req-g   (max (%decode-engine-gamma eng) (min 4 sal-len)))
                 (cap-g   (if (or stoch? (<= eff-mg 0) (<= rem-gen 1))
                            0
                            (min (- rem-gen 1)
                                 (clamp-gamma req-g
                                              (min eff-mg (- max-b 1))
                                              pos mseq))))
                 (eff-mn  (%effective-suffix-min-n eng))
                 (suf-cap (%effective-suffix-cap eng cap-g))
                 ;; Zero-Blit Tree-WY GDN unlocks multi-branch `EmmuKvBranchingTree.` (`<= 8` nodes)
                 ;; on non-PLE recurrent models (`openjev-4b`); only PLE models project to 1D chain!
                 (rec?      (decode-backend-recurrent? bk))
                 (lin-only? (and rec? (decode-backend-has-ple? bk)))
                 (tree-cap  (if (and rec? (not lin-only?)) (min (+ 1 suf-cap) 8) (+ 1 suf-cap)))
                 (eff-br    (if lin-only? 1 (.@ strat tree-branch)))
                 (tree-n0   (if (and use-tree? (> cap-g 0) (.@ strat enable-suffix?))
                              (suffix-drafter-propose-tree sd cur tree-cap eff-br toks-in pars-in eff-mn)
                              1))
                 (sal-xs  (let ((hs (%decode-engine-hot-suffix eng)))
                            (if (and sal-en? (> cap-g 0) (pair? (hot-suffix-record-tokens hs)))
                              (salvage-graft-plan-tokens
                                (plan-hot-suffix-graft hs pos mseq (min cap-g 4)
                                                       (.@ strat lossless?) #f))
                              '())))
                 ;; Native POO C4 Diamond Tree Composition: graft MTP + Zero-Cost Salvaged Suffix
                 ;; as parallel root branches inside ONE single EMMU-KV verify wave (including
                 ;; non-PLE GDN via Zero-Blit Tree-WY GDN up to 8 nodes!).
                 (graft-cap (if (and rec? (not lin-only?)) (min (+ 1 cap-g) 8) (+ 1 cap-g)))
                 (sdrv      (decode-engine-shadow-driver eng))
                 (tree-n
                   (if (and sdrv (not lin-only?) use-tree? (> cap-g 0) (= tree-n0 1))
                     (let* ((mtp-xs (if (and (.@ strat enable-mtp?) (decode-backend-mtp-draft-fn bk))
                                      ((decode-backend-mtp-draft-fn bk) cur (min 8 cap-g))
                                      '()))
                            (sec    (if (pair? sal-xs) (list sal-xs) '())))
                       (let-values (((tn _u)
                                     (shadow-draft-driver-shape-tree!
                                       sdrv cur mtp-xs sec graft-cap toks-in pars-in)))
                         tn))
                     (let ((tree-n1 (if (and (not lin-only?) use-tree? (> cap-g 0)
                                             (or (> tree-n0 1) (pair? sal-xs))
                                             (.@ strat enable-mtp?) (decode-backend-mtp-draft-fn bk))
                                      (let* ((rem-room (- graft-cap tree-n0))
                                             (mtp-xs   (if (> rem-room 0)
                                                         ((decode-backend-mtp-draft-fn bk) cur (min 8 rem-room))
                                                         '())))
                                        (%graft-tree-branch! toks-in pars-in tree-n0 graft-cap mtp-xs))
                                      tree-n0)))
                       (if (and (not lin-only?) use-tree? (> cap-g 0) (pair? sal-xs) (< tree-n1 graft-cap))
                         (%graft-tree-branch! toks-in pars-in tree-n1 graft-cap sal-xs)
                         tree-n1))))
                 (from-suffix? (> tree-n0 1)))
            (let-values (((draft lin-suf?) (if (> tree-n 1)
                                             (values '() from-suffix?)
                                             (%propose-draft eng cur cap-g pos mseq))))
            (let* ((used-suffix?  (or from-suffix? lin-suf?))
                   (used-salvage? (and (not used-suffix?) (pair? sal-xs)))
                   (dlen          (if (> tree-n 1) (- tree-n 1) (min cap-g (length draft))))
                   (B             (+ 1 dlen)))
            (if (= B 1)
              ;; Fast B=1 path (zero batch overhead when no draft or stochastic temp)
              (let ((wt0 (%now-ms)))
              (let-values (((nxt nanf) (step-fn cur temp (+ seed waves))))
                (if (or (< nxt 0) (> nanf 0))
                  (let* ((dt (max 0.001 (- (%now-ms) t0)))
                         (avg-a (if (> waves 0) (/ (exact->inexact emitted) (exact->inexact waves)) 0.0))
                         (tps   (/ (* (exact->inexact emitted) 1000.0) dt)))
                    (make-decode-telemetry
                     (.@ strat name) (.@ strat lossless?) emitted waves d-prop d-acc
                     full-acc rollbacks (%decode-engine-gamma eng) avg-a dt tps))
                  (let ((stop? (%eos? nxt eos-ids)))
                    (set! (%decode-engine-hot-suffix eng) (make-empty-hot-suffix (+ waves 1)))
                    (unless stop?
                      (when on-token-fn (on-token-fn nxt))
                      (when on-wave-end-fn (on-wave-end-fn))
                      (suffix-drafter-ingest! sd nxt)
                      (let ((l2p (%decode-engine-l2-prop eng)))
                        (when l2p (latent-propagator-observe-verified! l2p nxt #f 0)))
                      (when sdrv
                        (shadow-draft-driver-observe-wave!
                          sdrv (list nxt) (max 0.001 (- (%now-ms) wt0)) 0)))
                    (if stop?
                      (let* ((dt (max 0.001 (- (%now-ms) t0)))
                             (w1 (+ waves 1))
                             (avg-a (/ (exact->inexact emitted) (exact->inexact w1)))
                             (tps   (/ (* (exact->inexact emitted) 1000.0) dt)))
                        (make-decode-telemetry
                         (.@ strat name) (.@ strat lossless?) emitted w1 d-prop d-acc
                         (+ full-acc 1) rollbacks (%decode-engine-gamma eng) avg-a dt tps))
                      (lp nxt (+ emitted 1) (+ waves 1) d-prop d-acc (+ full-acc 1) rollbacks))))))
              ;; Speculative Batched / Causal Tree Verification path (`2 <= B <= max-batch`)
              (let ((wt0 (%now-ms)))
                (unless (> tree-n 1)
                  (s32vector-set! toks-in 0 cur)
                  (s32vector-set! pars-in 0 -1)
                  (let fill ((xs draft) (i 1))
                    (when (< i B)
                      (s32vector-set! toks-in i (car xs))
                      (s32vector-set! pars-in i (- i 1))
                      (fill (cdr xs) (+ i 1)))))
                (let-values (((n-acc nanf)
                              (if use-tree?
                                (let* ((cert (and ascent? (ascent-certify-spec-tree pars-in B)))
                                       (masks (and cert (causal-spec-tree-cert-ok? cert)
                                                   (causal-spec-tree-cert-ancestor-masks cert))))
                                  (vtree-fn toks-in pars-in masks B akb-pack temp (+ seed waves) toks-out))
                                (ver-fn toks-in B temp (+ seed waves) toks-out))))
                  (if (or (<= n-acc 0) (> nanf 0))
                    (let* ((dt (max 0.001 (- (%now-ms) t0)))
                           (avg-a (if (> waves 0) (/ (exact->inexact emitted) (exact->inexact waves)) 0.0))
                           (tps   (/ (* (exact->inexact emitted) 1000.0) dt)))
                      (make-decode-telemetry
                       (.@ strat name) (.@ strat lossless?) emitted waves (+ d-prop dlen) d-acc
                       full-acc rollbacks (%decode-engine-gamma eng) avg-a dt tps))
                    (begin
                      ;; Update confidence-gated suffix backoff (require >=2 drafted hits `n-acc >= 3`
                      ;; to ramp horizon past initial probe cap, preventing 1-token prose collocations
                      ;; from unlocking wide B=13..32 suffix waves!)
                      (when used-suffix?
                        (cond
                          ((>= n-acc 3)
                           (set! (%decode-engine-suffix-miss-streak eng) 0)
                           (set! (%decode-engine-suffix-hits eng)
                                 (+ (%decode-engine-suffix-hits eng) 1)))
                          ((= n-acc 2)
                           (set! (%decode-engine-suffix-miss-streak eng) 0))
                          (else
                           (set! (%decode-engine-suffix-miss-streak eng)
                                 (min 4 (+ (%decode-engine-suffix-miss-streak eng) 1))))))
                      ;; Capture Hot Suffix Salvage tail `[d_{n-acc}..d_W]` under Zero-Thrash Gate
                      ;; (Lean Thm `zero_thrash_rejects_cold_miss`: NEVER chain salvage on salvage miss,
                      ;;  NEVER salvage a cold unaligned suffix miss; allow 1-shot MTP synonym salvage!).
                      (let* ((draft-chain (if (pair? draft)
                                            draft
                                            (let cp ((i 1) (acc '()))
                                              (if (>= i B) (reverse acc)
                                                (cp (+ i 1) (cons (s32vector-ref toks-in i) acc))))))
                             (tgt-tok     (s32vector-ref toks-out (- n-acc 1)))
                             (tail-rem    (let drop ((xs draft-chain) (k (- n-acc 1)))
                                            (if (or (<= k 0) (null? xs)) xs (drop (cdr xs) (- k 1)))))
                             (aligned?    (and (pair? tail-rem) (pair? (cdr tail-rem))
                                               (= tgt-tok (cadr tail-rem))))
                             (from-mtp?   (and (not used-suffix?) (not used-salvage?))))
                        (if (and (< n-acc B) (>= (length draft-chain) 2)
                                 (not used-salvage?)
                                 (or (>= n-acc 2) aligned? from-mtp?))
                          (set! (%decode-engine-hot-suffix eng)
                                (capture-hot-suffix draft-chain (- n-acc 1) tgt-tok pos (+ waves 1)))
                          (set! (%decode-engine-hot-suffix eng) (make-empty-hot-suffix (+ waves 1)))))
                      ;; Update adaptive governor (Quint INV-7)
                      (set! (%decode-engine-gamma eng)
                            (next-governor-gamma (%decode-engine-gamma eng) n-acc B max-g))
                      ;; Emit accepted verified tokens in strict causal order until EOS or max-tokens
                      (let emit ((i 0) (em emitted) (last-tok cur) (hit-eos? #f))
                        (if (or (>= i n-acc) (>= em max-tokens) hit-eos?)
                          (let ((w1 (+ waves 1))
                                (dp1 (+ d-prop dlen))
                                (da1 (+ d-acc (- n-acc 1)))
                                (fa1 (if (= n-acc B) (+ full-acc 1) full-acc))
                                (rb1 (if (< n-acc B) (+ rollbacks 1) rollbacks)))
                            (when sdrv
                              (let ((acc-xs (let cp ((k 0) (a '()))
                                              (if (>= k n-acc) (reverse a)
                                                (cp (+ k 1) (cons (s32vector-ref toks-out k) a))))))
                                (shadow-draft-driver-observe-wave!
                                  sdrv acc-xs (max 0.001 (- (%now-ms) wt0)) (max 0 (- n-acc 1)))))
                            (when on-wave-end-fn (on-wave-end-fn))
                            (if hit-eos?
                              (let* ((dt (max 0.001 (- (%now-ms) t0)))
                                     (avg-a (/ (exact->inexact em) (exact->inexact w1)))
                                     (tps   (/ (* (exact->inexact em) 1000.0) dt)))
                                (make-decode-telemetry
                                 (.@ strat name) (.@ strat lossless?) em w1 dp1 da1
                                 fa1 rb1 (%decode-engine-gamma eng) avg-a dt tps))
                              (lp last-tok em w1 dp1 da1 fa1 rb1)))
                          (let ((tk (s32vector-ref toks-out i)))
                            (if (%eos? tk eos-ids)
                              (emit n-acc em last-tok #t)
                              (begin
                                (when on-token-fn (on-token-fn tk))
                                (suffix-drafter-ingest! sd tk)
                                (let ((l2p (%decode-engine-l2-prop eng)))
                                  (when l2p (latent-propagator-observe-verified! l2p tk #f 0)))
                                (emit (+ i 1) (+ em 1) tk #f)))))))))))))))))))
