;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO + L1 `json-proto` Speculative Decode Strategy Hierarchy, COW Registry,
;;; & Shannon Predictive Entropy Wave-Width Governor Helpers
;;; (`runtime/epistemic-collapse/engine-strategies.ss`).
;;;
;;; Extracted from `runtime/epistemic-collapse/engine.ss` per Vyzo `26.02`
;;; modular style while preserving 100% export & `.o1` struct ABI parity.

(import (only-in :clan/poo/object .def .@ .+)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 make-cow-registry cow-registry-get cow-registry-put! cow-registry-keys platform-max-batch-cap)
        "types.ss")

(export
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
  entropy-governed-wave-width
  entropy-governed-quotient-verify-wave!
  clamp-gamma
  next-governor-gamma)

;; 1. POO + L1 json-proto Strategy Hierarchy
(.def DecodeBase.
  name: "decode-base" mode: "spec-tree" lossless?: #t max-batch: 32 max-gamma: 15 init-gamma: 4
  enable-suffix?: #t suffix-min-n: 2 suffix-max-n: 8 enable-mtp?: #f enable-tree?: #f tree-branch: 2
  expert-budget: 0 use-ascent-causal?: #t use-scheme-amx?: #t persistent-rpc?: #t
  description: "Base prototype for Kontinuum model-blind lossless Shannon-entropy-governed decode strategies")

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
