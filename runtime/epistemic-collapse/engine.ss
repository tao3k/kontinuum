;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Model-Blind Speculative Decode Engine (`runtime/epistemic-collapse/engine.ss`).
;;; Multi-platform POO + `json-proto` strategies, COW strategy registry,
;;; EntropyTreeGovernor-governed multi-tier drafting (Suffix/MTP/Tree),
;;; lossless verify/rollback, and ExecutionResidencyGovernor wave governance.

(import (only-in :clan/poo/object .def .@ .+ .call .has?)
        (only-in :clan/poo/type validate)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy wave-gov-moe-spec-wave-admissible?)
        (only-in :tao3k/kontinuum/profiles/inference/wave-execution-governor WaveExecutionGovernorSpec.)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-unique-anchor-suffix-enabled?)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 trace-jit-graft-budget trace-jit-observe-admissible?
                 speculative-cold-suffix-min-n speculative-cold-suffix-wave-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 silicon-entropy-sanitize-mbits entropy-feedback-govern-gamma)
        (only-in :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
                 trace-jit-stage-commit-decision)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor? logit-entropy-sensor-poll-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
                 entropy-certificate-bridge? entropy-certificate-bridge-observe-wave!)
        (only-in "trace-jit-wave-bridge.ss"
                 trace-jit-wave-bridge? trace-jit-bridge-reset-context!
                 trace-jit-bridge-seed-tokens! trace-jit-bridge-peek-chain!
                 trace-jit-bridge-record-hit! trace-jit-bridge-observe-committed!
                 trace-jit-bridge-flush-tail!)
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 make-cow-registry cow-registry-get cow-registry-put! cow-registry-keys platform-max-batch-cap)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 exec-residency-current-decode-wave-admit? exec-residency-current-decode-gamma)
        "types.ss"
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/wavefront/causal-spec
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  ;; POO + json-proto Decode Strategy Prototypes & Registry
  DecodeBase.
  B1BaselineDecode.
  EntropyCascadedDecode.
  LosslessSpecDecode.
  MtpHybridDecode.
  TreeSpecDecode.
  register-decode-strategy!
  register-decode-json-file!
  registered-decode-strategies
  resolve-decode-strategy
  ;; Shannon Predictive Entropy First-Law Governor & Quotient Verify helpers
  entropy-governed-wave-width
  entropy-governed-quotient-verify-wave!
  clamp-gamma
  next-governor-gamma
  ;; Pluggable Multi-Platform Backend & Engine Lifecycle
  (struct-out decode-backend)
  decode-backend-recurrent? decode-backend-has-moe?
  decode-backend-update-lmhead-seeds!
  decode-backend-pruner-stats
  decode-backend-enable-certified-moe-sparse! decode-backend-disable-certified-moe-sparse! decode-backend-moe-sparse-stats
  make-actuator-decode-backend
  make-decode-engine
  decode-engine?
  decode-engine-strategy
  decode-engine-entropy-governor
  decode-engine-bpat-stats
  decode-engine-attach-l2-propagator!
  decode-engine-l2-propagator
  decode-engine-attach-trace-jit-bridge!
  decode-engine-trace-jit-bridge
  decode-engine-attach-entropy-sensor!
  decode-engine-entropy-sensor
  decode-engine-attach-cert-bridge!
  decode-engine-cert-bridge
  decode-engine-reset!
  decode-engine-run!)

;; 1. POO + L1 json-proto Strategy Hierarchy
(.def DecodeBase.
  name: "decode-base" mode: "spec-tree" lossless?: #t max-batch: 32 max-gamma: 15 init-gamma: 4
  enable-suffix?: #t suffix-min-n: 2 suffix-max-n: 8 enable-mtp?: #f enable-tree?: #f tree-branch: 2
  expert-budget: 0 use-ascent-causal?: #t use-scheme-amx?: #t persistent-rpc?: #t
  description: "Base prototype for Kontinuum model-blind lossless Shannon-entropy-governed decode strategies")

(def *salvage-graft-enabled* (make-parameter #t))

(def B1BaselineJson      (json-proto DecodeStrategyContract "./strategies/b1-baseline.json"))
(def EntropyCascadedJson (json-proto DecodeStrategyContract "./strategies/entropy-cascaded.json"))
(def LosslessSpecJson    (json-proto DecodeStrategyContract "./strategies/lossless-spec.json"))
(def MtpHybridJson       (json-proto DecodeStrategyContract "./strategies/mtp-hybrid.json"))
(def TreeSpecJson        (json-proto DecodeStrategyContract "./strategies/tree-spec.json"))

(.def (B1BaselineDecode.      @ [B1BaselineJson      DecodeBase.]))
(.def (EntropyCascadedDecode. @ [EntropyCascadedJson DecodeBase.]))
(.def (LosslessSpecDecode.    @ [LosslessSpecJson    DecodeBase.]))
(.def (MtpHybridDecode.       @ [MtpHybridJson       DecodeBase.]))
(.def (TreeSpecDecode.        @ [TreeSpecJson        DecodeBase.]))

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
  (register-decode-strategy! (.+ base-proto (json-proto-at DecodeStrategyContract json-path dir))))
(def (registered-decode-strategies) (cow-registry-keys +decode-strategy-registry+))
(def (resolve-decode-strategy name)
  (or (cow-registry-get +decode-strategy-registry+ name #f)
      (error "resolve-decode-strategy: unknown strategy" name (registered-decode-strategies))))
(for-each register-decode-strategy!
          (list B1BaselineDecode. EntropyCascadedDecode. LosslessSpecDecode. MtpHybridDecode. TreeSpecDecode.))

;; 2. Shannon Predictive Entropy Wave Width Governor & Bounded Horizon Clamps
(def (entropy-governed-wave-width (gov : entropy-tree-governor) (entropy-bits : :flonum)
                                  (path-probs : :f32vector) (avail-n : :fixnum)
                                  (max-hw-b : :fixnum := 16)
                                  (obs-ratio-fn : :procedure := (lambda (_b) 0.0))) => :fixnum
  (entropy-width-decision-chosen-width
    (entropy-governor-select-width gov entropy-bits path-probs avail-n max-hw-b obs-ratio-fn)))

;; Verify a speculative draft wave under explicit dual syscall mode
;; (`strict-bit-zero-ulp` vs `canonical-quotient-zero-ulp`) and record its
;; exact accepted tokens, observer cost, and Byzantine state digest in `gov`.
(def (entropy-governed-quotient-verify-wave!
      (gov : entropy-tree-governor)
      (syscall-mode : :symbol)
      norm-fn
      draft-tokens
      target-tokens
      kl-milli-list
      (delta-kl-limit-milli : :fixnum)
      (wave-ms : :flonum)
      (obs-ms : :flonum := 0.0)
      (wave-bytes-override : :flonum := -1.0)
      (obs-bytes : :flonum := 0.0)
      (predicted-el : :flonum := 0.0))
  (entropy-governor-verify-and-observe-quotient-wave!
    gov syscall-mode norm-fn draft-tokens target-tokens kl-milli-list
    delta-kl-limit-milli wave-ms obs-ms wave-bytes-override obs-bytes predicted-el))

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
;;   - pos-fn:                () -> current kv pos
;;   - max-seq-fn:            () -> max sequence length
;;   - eos-ids:               list of stop token IDs
(defstruct decode-backend
  (step-fn
   verify-batch-fn
   verify-tree-fn
   set-causal-experts-fn
   mtp-draft-fn
   pos-fn
   max-seq-fn
   eos-ids)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#decode-backend)

(defstruct %backend-meta ((recurrent? : :boolean) (has-moe? : :boolean) (has-ple? : :boolean) actuator) final: #t)

(def +backend-meta-gate+  (make-completion-fifo-gate 'decode-backend-meta))
(def +backend-meta-table+ (make-hash-table-eq weak-keys: #t))

(def (%backend-meta-ref bk)
  (with-completion-fifo-gate +backend-meta-gate+
    (hash-get +backend-meta-table+ bk)))

(def (decode-backend-recurrent? bk) (let ((m (%backend-meta-ref bk))) (and m (%backend-meta-recurrent? m))))
(def (decode-backend-has-moe? bk)   (let ((m (%backend-meta-ref bk))) (and m (%backend-meta-has-moe? m))))
(def (decode-backend-has-ple? bk)   (let ((m (%backend-meta-ref bk))) (and m (%backend-meta-has-ple? m))))

(def (decode-backend-update-lmhead-seeds! bk tok-list)
  (let* ((m (%backend-meta-ref bk)) (act (and m (%backend-meta-actuator m))))
    (when (and act (pair? tok-list) (.has? act .update-lmhead-seeds!))
      (.call act .update-lmhead-seeds! tok-list))))

(def (decode-backend-pruner-stats bk)
  (let* ((m (%backend-meta-ref bk)) (act (and m (%backend-meta-actuator m))))
    (and act (.has? act .pruner-stats) (.call act .pruner-stats))))

(def (decode-backend-enable-certified-moe-sparse! bk (active-k 4) (strict-0ulp? #t))
  (let* ((m (%backend-meta-ref bk)) (act (and m (%backend-meta-actuator m))))
    (and act (.has? act .enable-certified-moe-sparse!)
         (.call act .enable-certified-moe-sparse! active-k strict-0ulp?))))
(def (decode-backend-disable-certified-moe-sparse! bk)
  (let* ((m (%backend-meta-ref bk)) (act (and m (%backend-meta-actuator m))))
    (when (and act (.has? act .disable-certified-moe-sparse!))
      (.call act .disable-certified-moe-sparse!))))
(def (decode-backend-moe-sparse-stats bk)
  (let* ((m (%backend-meta-ref bk)) (act (and m (%backend-meta-actuator m))))
    (and act (.has? act .moe-sparse-stats) (.call act .moe-sparse-stats))))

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
  (when (and require-0ulp? (.has? actuator .enable-exact-lmhead-pruner!))
    (.call actuator .enable-exact-lmhead-pruner!))
  (let-values (((fwd-fn _sched-st _sched)
                (make-continuation-forward-fn
                  actuator scheduler-proto aux-thunk-box require-0ulp? profile-override)))
  (let* ((prof     (or profile-override (.@ actuator profile)))
         (pref-sn? (profile-prefer-snap-over-ro-gdn? prof))
         (inl-sn?  (and (.@ actuator inline-recur-snap?) #t))
         (has-rec? (.call actuator .has-recurrent?))
         (has-moe? (and (.has? actuator .has-moe?) (.call actuator .has-moe?)))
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
     pos-fn
     mseq-fn
     eos-ids)))
      (with-completion-fifo-gate +backend-meta-gate+
        (hash-put! +backend-meta-table+ bk
                   (make-%backend-meta (and has-rec? #t) (and has-moe? #t) (and has-ple? #t) actuator)))
      bk))))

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
   l2-prop
   entropy-gov
   trace-jit
   entropy-sens
   cert-bridge)
  transparent: #t
  id: tao3k/kontinuum#decode-engine)

(def decode-engine? %decode-engine?)
(def decode-engine-strategy %decode-engine-strategy)
(def decode-engine-entropy-governor %decode-engine-entropy-gov)
(def decode-engine-l2-propagator %decode-engine-l2-prop)
(def decode-engine-trace-jit-bridge %decode-engine-trace-jit)
(def decode-engine-entropy-sensor %decode-engine-entropy-sens)
(def decode-engine-cert-bridge %decode-engine-cert-bridge)
(def (decode-engine-bpat-stats (eng : %decode-engine)) (entropy-governor-stats (%decode-engine-entropy-gov eng)))
(def (decode-engine-attach-l2-propagator! (eng : %decode-engine) prop) (set! (%decode-engine-l2-prop eng) prop) eng)
(def (decode-engine-attach-trace-jit-bridge! (eng : %decode-engine) bridge)
  (set! (%decode-engine-trace-jit eng) (and (trace-jit-wave-bridge? bridge) bridge)) eng)
(def (decode-engine-attach-entropy-sensor! (eng : %decode-engine) sens)
  (set! (%decode-engine-entropy-sens eng) (and (logit-entropy-sensor? sens) sens)) eng)
(def (decode-engine-attach-cert-bridge! (eng : %decode-engine) bridge)
  (set! (%decode-engine-cert-bridge eng) (and (entropy-certificate-bridge? bridge) bridge)) eng)

(def (make-decode-engine strategy-or-name (backend : decode-backend)
                         entropy-gov: (egov #f))
  (let* ((strat (if (string? strategy-or-name)
                  (resolve-decode-strategy strategy-or-name)
                  strategy-or-name)))
    (validate DecodeStrategyContract strat)
    (let* ((smin (.@ strat suffix-min-n))
           (smax (.@ strat suffix-max-n))
           (mb   (.@ strat max-batch))
           (ig   (min (.@ strat max-gamma) (max 0 (.@ strat init-gamma))))
           (gov  (if (entropy-tree-governor? egov)
                   egov
                   (create-entropy-tree-governor
                     2380000000.0 (decode-backend-has-moe? backend) (decode-backend-recurrent? backend)))))
      (make-%decode-engine strat backend (make-suffix-drafter smin smax 8192) ig
                           (make-s32vector (max 1 mb) 0) (make-s32vector (max 1 mb) -1)
                           (make-s32vector (max 1 mb) 0) 0 0 (make-empty-hot-suffix 0)
                           #f gov #f #f #f))))

(def (decode-engine-reset! (eng : %decode-engine) (prompt-toks '()))
  (let ((strat (%decode-engine-strategy eng))
        (sd    (%decode-engine-suffix eng))
        (l2p   (%decode-engine-l2-prop eng))
        (tjb   (%decode-engine-trace-jit eng)))
    (suffix-drafter-reset! sd)
    (entropy-governor-reset! (%decode-engine-entropy-gov eng))
    (when (pair? prompt-toks) (suffix-drafter-ingest-list! sd prompt-toks))
    (when l2p (latent-propagator-reset! l2p prompt-toks))
    (when (trace-jit-wave-bridge? tjb)
      (trace-jit-bridge-reset-context! tjb)
      (when (pair? prompt-toks) (trace-jit-bridge-seed-tokens! tjb prompt-toks)))
    (set! (%decode-engine-gamma eng)
          (min (.@ strat max-gamma) (max 0 (.@ strat init-gamma))))
    (set! (%decode-engine-suffix-miss-streak eng) 0)
    (set! (%decode-engine-suffix-hits eng) 0)
    (set! (%decode-engine-hot-suffix eng) (make-empty-hot-suffix 0))
    eng))

(def (%eos? tok eos-ids)
  (and (pair? eos-ids) (memv tok eos-ids) #t))

;; Pure SSOT Maxwell's Demon cold-suffix anchor floor (`SAC-37`).
(def (%effective-suffix-min-n (eng : %decode-engine))
  (let* ((strat (%decode-engine-strategy eng)) (bk (%decode-engine-backend eng)))
    (speculative-cold-suffix-min-n
      (.@ strat suffix-min-n) (.@ strat suffix-max-n)
      (and (.@ strat enable-mtp?) (decode-backend-mtp-draft-fn bk) #t)
      (decode-backend-recurrent? bk) (decode-backend-has-moe? bk)
      (%decode-engine-suffix-hits eng) (%decode-engine-suffix-miss-streak eng))))

(def (%effective-suffix-cap (eng : %decode-engine) (cap-g : :fixnum))
  (let ((hits   (%decode-engine-suffix-hits eng))
        (streak (%decode-engine-suffix-miss-streak eng)))
    (cond
      ((and (= hits 0) (>= streak 1)) (min cap-g 2))
      ((or (= hits 0) (> streak 0))   (min cap-g 4))
      ((= hits 1)                     (min cap-g 8))
      (else cap-g))))

(def (%s32-prefix->list (buf : :s32vector) (n : :fixnum))
  (let lp ((i (fx- n 1)) (acc '()))
    (if (fx< i 0)
      acc
      (lp (fx- i 1) (cons (s32vector-ref buf i) acc)))))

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
             (t1 (if (and (.@ strat enable-suffix?) (fx> suf-cap 0))
                   (let* ((buf (make-s32vector suf-cap 0))
                          (n   (suffix-drafter-propose-into! sd suf-cap buf 0 eff-mn (active-headroom-unique-anchor-suffix-enabled?))))
                     (%s32-prefix->list buf n))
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
              ;; Tier-2B: Zero-GPU-cost Hot Suffix Salvage (strict 0-ULP re-verified!)
              (let* ((hs (%decode-engine-hot-suffix eng))
                     (sal (if (and (*salvage-graft-enabled*)
                                   (pair? (hot-suffix-record-tokens hs)))
                            (salvage-graft-plan-tokens
                              (plan-hot-suffix-graft hs pos mseq (min cap-gamma 4)
                                                     (.@ strat lossless?) #f))
                            '())))
                (if (pair? sal)
                  (values sal #f)
                  (let ((l2p (%decode-engine-l2-prop eng)))
                    (values (if (and l2p (latent-propagator-state-has-prev-sketch? l2p))
                              (let* ((lim (fxmin cap-gamma 4))
                                     (buf (make-s32vector lim 0))
                                     (n   (latent-propagator-propose-into! l2p lim buf 0.0 0)))
                                (%s32-prefix->list buf n))
                              '())
                            #f)))))))))))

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

(def (%now-ms) (* 1000.0 (host-clock-now-s)))

(def (%poll-entropy-sensor! (eng : %decode-engine) egov (B : :fixnum))
  (let* ((sens (%decode-engine-entropy-sens eng))
         (cb   (%decode-engine-cert-bridge eng))
         (meta (with-completion-fifo-gate +backend-meta-gate+
                 (hash-get +backend-meta-table+ (%decode-engine-backend eng))))
         (act  (and meta (%backend-meta-actuator meta))))
    (let-values (((pf? ph pm)
                  (if (and act (fx= B 1) (.has? act .pruner-fresh-margin))
                    (.call act .pruner-fresh-margin)
                    (values #f 0.0 0.0))))
      (if pf?
        (let* ((_ew (entropy-governor-observe-silicon-entropy! egov ph))
               (hm  (silicon-entropy-sanitize-mbits (flfinite? ph) (inexact->exact (round (* ph 1000.0)))))
               (mg  (if (and (flfinite? pm) (fl>= pm 0.0)) (inexact->exact (round (* pm 1000.0))) 0)))
          (when (entropy-certificate-bridge? cb) (entropy-certificate-bridge-observe-wave! cb #t hm mg))
          (values #t hm mg))
        (if (logit-entropy-sensor? sens)
          (let-values (((fresh? _mx sh mm) (logit-entropy-sensor-poll-wave! sens B)))
            (if fresh?
              (let* ((_ew (entropy-governor-observe-silicon-entropy! egov sh))
                     (hm  (silicon-entropy-sanitize-mbits (flfinite? sh) (inexact->exact (round (* sh 1000.0)))))
                     (mg  (if (and (flfinite? mm) (fl>= mm 0.0)) (inexact->exact (round (* mm 1000.0))) 0)))
                (when (entropy-certificate-bridge? cb) (entropy-certificate-bridge-observe-wave! cb #t hm mg))
                (values #t hm mg))
              (begin
                (when (entropy-certificate-bridge? cb) (entropy-certificate-bridge-observe-wave! cb #f 0 0))
                (values #f 0 0))))
          (values #f 0 0))))))

(def (%decode-finish strat emitted waves d-prop d-acc full-acc rollbacks gamma t0)
  (let* ((dt (max 0.001 (- (%now-ms) t0)))
         (avg-a (if (> waves 0) (/ (exact->inexact emitted) (exact->inexact waves)) 0.0))
         (tps (/ (* (exact->inexact emitted) 1000.0) dt)))
    (make-decode-telemetry (.@ strat name) (.@ strat lossless?) emitted waves d-prop d-acc
                           full-acc rollbacks gamma avg-a dt tps)))

(def (decode-engine-run! (eng : %decode-engine)
                         (first-tok : :fixnum)
                         prompt-toks
                         (max-tokens : :fixnum)
                         (temp 0.0)
                         (seed 42)
                         (on-token-fn #f)
                         (on-wave-end-fn #f)
                         (allow-stoch-spec? #f)
                         (stop-check-fn #f))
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
         (akb-pack  (* (if (.@ strat lossless?) 0 (.@ strat expert-budget)) 256))
         (causal-fn (decode-backend-set-causal-experts-fn bk))
         (toks-in   (%decode-engine-toks-in eng))
         (pars-in   (%decode-engine-toks-in eng))
         (toks-out  (%decode-engine-toks-out eng))
         (egov      (%decode-engine-entropy-gov eng))
         (tjb       (%decode-engine-trace-jit eng))
         (tjb-ok?   (and (trace-jit-wave-bridge? tjb) #t))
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
        (suffix-drafter-ingest! sd first-tok)
        (when tjb-ok? (trace-jit-bridge-seed-tokens! tjb (list first-tok)))))
    (let lp ((cur first-tok)
             (emitted 0)
             (waves 0)
             (d-prop 0)
             (d-acc 0)
             (full-acc 0)
             (rollbacks 0))
      (let* ((pos (pos-fn))
             (mseq (mseq-fn)))
        (if (or (>= emitted max-tokens) (>= (+ pos 1) mseq)
                (and stop-check-fn (stop-check-fn))
                (not (exec-residency-current-decode-wave-admit?)))
          (begin
            (when (and tjb-ok? (trace-jit-observe-admissible? 4 4 48 stoch?)) (trace-jit-bridge-flush-tail! tjb))
            (%decode-finish strat emitted waves d-prop d-acc full-acc rollbacks (%decode-engine-gamma eng) t0))
          (let* ((rem-gen (- max-tokens emitted))
                 (eff-mg  (exec-residency-current-decode-gamma max-g))
                 (sal-en? (and (*salvage-graft-enabled*) #t))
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
                              (suffix-drafter-propose-tree sd cur tree-cap eff-br toks-in pars-in eff-mn (active-headroom-unique-anchor-suffix-enabled?))
                              1))
                 (sal-xs  (let ((hs (%decode-engine-hot-suffix eng)))
                            (if (and sal-en? (> cap-g 0) (pair? (hot-suffix-record-tokens hs)))
                              (salvage-graft-plan-tokens
                                (plan-hot-suffix-graft hs pos mseq (min cap-g 4)
                                                       (.@ strat lossless?) #f))
                              '())))
                 (graft-cap (if (and rec? (not lin-only?)) (min (+ 1 cap-g) 8) (+ 1 cap-g)))
                 (tjit-pair
                   (if (and tjb-ok? (.@ strat lossless?) (not stoch?) (> cap-g 0))
                     (let-values (((_wl td tr _ml)
                                   (trace-jit-bridge-peek-chain! tjb cur (+ 1 cap-g) rec? #f #f (+ 1 cap-g))))
                       (if (u32vector? td)
                         (let ((n (trace-jit-graft-budget #t stoch? cap-g 1 (+ 1 cap-g) (u32vector-length td))))
                           (cons tr (let cp ((i (- n 1)) (acc '())) (if (< i 0) acc (cp (- i 1) (cons (u32vector-ref td i) acc))))))
                         '(#f)))
                     '(#f)))
                 (tjit-tier (car tjit-pair))
                 (tjit-xs   (cdr tjit-pair))
                 (tree-n2
                   (let ((tree-n1 (if (and (not lin-only?) use-tree? (> cap-g 0)
                                           (or (> tree-n0 1) (pair? sal-xs) (pair? tjit-xs))
                                           (.@ strat enable-mtp?) (decode-backend-mtp-draft-fn bk))
                                    (let* ((rem-room (- graft-cap tree-n0))
                                           (mtp-xs   (if (> rem-room 0) ((decode-backend-mtp-draft-fn bk) cur (min 8 rem-room)) '())))
                                      (%graft-tree-branch! toks-in pars-in tree-n0 graft-cap mtp-xs))
                                    tree-n0)))
                     (if (and (not lin-only?) use-tree? (> cap-g 0) (pair? sal-xs) (< tree-n1 graft-cap))
                       (%graft-tree-branch! toks-in pars-in tree-n1 graft-cap sal-xs) tree-n1)))
                 (tjit-bud  (trace-jit-graft-budget (.@ strat lossless?) stoch? cap-g tree-n2 graft-cap (length tjit-xs)))
                 (tree-n    (if (and use-tree? (> tjit-bud 0))
                              (begin (when (<= tree-n2 1) (s32vector-set! toks-in 0 cur) (s32vector-set! pars-in 0 -1))
                                     (%graft-tree-branch! toks-in pars-in (max 1 tree-n2) graft-cap
                                       (let take ((xs tjit-xs) (k tjit-bud) (acc '()))
                                         (if (or (<= k 0) (null? xs)) (reverse acc) (take (cdr xs) (- k 1) (cons (car xs) acc))))))
                              tree-n2))
                 (used-tjit? (trace-jit-stage-commit-decision (pair? tjit-xs) use-tree? (> tree-n tree-n2) (and (not use-tree?) (pair? tjit-xs))))
                 (_rec-tjit  (when (and used-tjit? tjb-ok? (symbol? tjit-tier)) (trace-jit-bridge-record-hit! tjb tjit-tier)))
                 (from-suffix? (> tree-n0 1)))
            (let-values (((draft lin-suf?) (cond ((> tree-n 1) (values '() from-suffix?))
                                                 ((and (not use-tree?) (pair? tjit-xs)) (values tjit-xs #f))
                                                 (else (%propose-draft eng cur cap-g pos mseq)))))
            (let* ((used-suffix?  (or from-suffix? lin-suf?))
                   (used-salvage? (and (not used-suffix?) (pair? sal-xs)))
                   (raw-dlen      (if (> tree-n 1) (- tree-n 1) (min cap-g (length draft))))
                   (raw-B         (+ 1 raw-dlen))
                   (obs-tau-m     (inexact->exact (round (* (entropy-governor-tau-for-width egov raw-B) 1000.0))))
                   (moe-roi-ok?   (wave-gov-moe-spec-wave-admissible?
                                    raw-B raw-dlen (decode-backend-has-moe? bk) (and (decode-backend-mtp-draft-fn bk) #t) used-tjit?
                                    obs-tau-m (if (fx<= obs-tau-m 1600) 2 (:- (.@ WaveExecutionGovernorSpec. moe-no-mtp-min-draft-len) :fixnum))
                                    (:- (.@ WaveExecutionGovernorSpec. moe-no-mtp-max-tau-milli) :fixnum)))
                   (cold-ok?      (and moe-roi-ok?
                                       (or (<= raw-B 1) (not used-suffix?)
                                           (and (entropy-governor-admit-cold-probe?
                                                  egov eff-mn raw-B (> (%decode-engine-suffix-hits eng) 0) #f)
                                                (speculative-cold-suffix-wave-admissible?
                                                  raw-B eff-mn rec? (decode-backend-has-moe? bk) (%decode-engine-suffix-hits eng)
                                                  (entropy-tree-governor-live-h-valid? egov)
                                                  (inexact->exact (round (* (entropy-tree-governor-live-h-ewma egov) 1000.0))) obs-tau-m)))))
                   (dlen          (if cold-ok? raw-dlen 0))
                   (B             (if cold-ok? raw-B 1)))
            (if (= B 1)
              ;; Fast B=1 path (zero batch overhead when no draft or stochastic temp)
              (let ((wt0 (%now-ms)))
              (let-values (((nxt nanf) (step-fn cur temp (+ seed waves))))
                (if (or (< nxt 0) (> nanf 0))
                  (%decode-finish strat emitted waves d-prop d-acc full-acc rollbacks (%decode-engine-gamma eng) t0)
                  (let ((stop? (%eos? nxt eos-ids)))
                    (entropy-governor-observe-wave! egov 1 1 (max 0.01 (- (%now-ms) wt0)))
                    (%poll-entropy-sensor! eng egov 1)
                    (set! (%decode-engine-hot-suffix eng) (make-empty-hot-suffix (+ waves 1)))
                    (unless stop?
                      (when on-token-fn (on-token-fn nxt))
                      (when on-wave-end-fn (on-wave-end-fn))
                      (suffix-drafter-ingest! sd nxt)
                      (when (and tjb-ok? (trace-jit-observe-admissible? 4 4 48 stoch?))
                        (s32vector-set! toks-out 0 nxt)
                        (trace-jit-bridge-observe-committed! tjb cur toks-out 1 #f #f))
                      (let ((l2p (%decode-engine-l2-prop eng)))
                        (when l2p (latent-propagator-observe-verified! l2p nxt #f 0))))
                    (if stop?
                      (begin
                        (when (and tjb-ok? (trace-jit-observe-admissible? 4 4 48 stoch?)) (trace-jit-bridge-flush-tail! tjb))
                        (%decode-finish strat emitted (+ waves 1) d-prop d-acc (+ full-acc 1) rollbacks (%decode-engine-gamma eng) t0))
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
                    (%decode-finish strat emitted waves (+ d-prop dlen) d-acc full-acc rollbacks (%decode-engine-gamma eng) t0)
                    (begin
                      (entropy-governor-observe-wave! egov B n-acc (max 0.01 (- (%now-ms) wt0)))
                      (when (and tjb-ok? (trace-jit-observe-admissible? 4 4 48 stoch?))
                        (trace-jit-bridge-observe-committed! tjb cur toks-out n-acc used-tjit? #f))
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
                      ;; Update adaptive governor with closed-loop silicon entropy feedback
                      (let-values (((s-fresh? s-hm s-mg) (%poll-entropy-sensor! eng egov B)))
                        (set! (%decode-engine-gamma eng)
                              (entropy-feedback-govern-gamma
                                (%decode-engine-gamma eng) n-acc B max-g s-fresh? s-hm s-mg)))
                      ;; Emit accepted verified tokens in strict causal order until EOS or max-tokens
                      (let emit ((i 0) (em emitted) (last-tok cur) (hit-eos? #f))
                        (if (or (>= i n-acc) (>= em max-tokens) hit-eos?)
                          (let ((w1 (+ waves 1))
                                (dp1 (+ d-prop dlen))
                                (da1 (+ d-acc (- n-acc 1)))
                                (fa1 (if (= n-acc B) (+ full-acc 1) full-acc))
                                (rb1 (if (< n-acc B) (+ rollbacks 1) rollbacks)))
                            (when on-wave-end-fn (on-wave-end-fn))
                            (if hit-eos?
                              (begin
                                (when (and tjb-ok? (trace-jit-observe-admissible? 4 4 48 stoch?)) (trace-jit-bridge-flush-tail! tjb))
                                (%decode-finish strat em w1 dp1 da1 fa1 rb1 (%decode-engine-gamma eng) t0))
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
