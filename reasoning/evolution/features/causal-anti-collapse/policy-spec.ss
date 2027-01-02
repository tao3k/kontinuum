;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Two-Tier Capability-Separated POO JSON Prototype Policy Specification
;;; (`reasoning/evolution/features/causal-anti-collapse/policy-spec.ss`).
;;;
;;; Architectural separation:
;;;   - Tier 1 (`CausalAntiCollapseTunableContract` / LLM-visible projection):
;;;       ONLY the 6 bounded adaptive knobs (`damping_margin_nats`, `subspace_ttl_waves`,
;;;       `rolling_d3_moderate_bp`, `novel_bigram_min_bp`, `collapse_debt_limit`,
;;;       `think_close_debt_limit`) are projected to JSON or accepted in adaptive patches.
;;;   - Tier 2 (`CausalAntiCollapseSealedCore.` / built-in immutable invariants):
;;;       Internal safety bounds (`hard-max-delta-nats = 14.0`, `hard-min-d3-severe-bp = 3800`,
;;;       `eos-escape-excluded? = #t`, `think-never-kills-turn? = #t`,
;;;       `healthy-zero-perturbation? = #t`, `zero-extra-gpu-waves? = #t`) are NEVER
;;;       projected into LLM-visible JSON and NEVER mutable via JSON patches.
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/ReasoningCausalAntiCollapseSafety.lean` (Sections 14-16, 16/16 theorems)
;;;   - Quint:  `dev/proofs/quint/reasoning-causal-anti-collapse/reasoning_causal_anti_collapse_spec.qnt` (24/24 mutants)

(import :std/sync/atomic
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@ object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out causal-anti-collapse-policy)
  CausalAntiCollapseTunableContract
  CausalAntiCollapseTunableDefaults.
  CausalAntiCollapseSealedCore.
  CausalAntiCollapsePolicySpec.
  +causal-tunable-json-keys+
  +causal-sealed-json-keys+
  causal-policy-tunable-admissible?
  causal-policy-project-tunable-hash
  causal-policy-project-tunable-json
  causal-policy-apply-json-patch!
  causal-policy-coherent-for-llm-patch?
  causal-policy-apply-coherent-json-patch!
  causal-policy-self-adapt-margin
  causal-policy-tunable-field-tuples
  causal-policy-reset-default!
  current-causal-anti-collapse-policy
  causal-policy-adaptive-delta
  causal-policy-patch-stats)

;; Immutable unboxed snapshot combining Tier-1 tunable knobs + Tier-2 sealed invariants.
(defstruct causal-anti-collapse-policy
  (;; Tier 1: LLM-visible tunable knobs (bounded by formal envelope)
   (damping-margin-nats    : :flonum)  ;; [0.5, 4.0]
   (subspace-ttl-waves     : :fixnum)  ;; [1, 6]
   (rolling-d3-moderate-bp : :fixnum)  ;; [3800, 5500]
   (novel-bigram-min-bp    : :fixnum)  ;; [3500, 6000]
   (collapse-debt-limit    : :fixnum)  ;; [12, 36]
   (think-close-debt-limit : :fixnum)  ;; [4, 12]
   ;; Tier 2: Sealed internal invariant core (NEVER projected, NEVER patchable)
   (hard-max-delta-nats    : :flonum)  ;; sealed = 14.0
   (hard-min-d3-severe-bp  : :fixnum)  ;; sealed = 3800
   (eos-escape-excluded?   : :boolean) ;; sealed = #t
   (think-never-kills?     : :boolean) ;; sealed = #t
   (healthy-zero-perturb?  : :boolean) ;; sealed = #t
   (zero-extra-gpu-waves?  : :boolean) ;; sealed = #t
   (policy-epoch           : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-anti-collapse-policy)

;; Strict key partition matching Lean 4 `PolicyKey`:
;; ONLY keys in `+causal-tunable-json-keys+` are visible to the LLM or accepted in JSON patches.
(def +causal-tunable-json-keys+
  '("damping_margin_nats"
    "subspace_ttl_waves"
    "rolling_d3_moderate_bp"
    "novel_bigram_min_bp"
    "collapse_debt_limit"
    "think_close_debt_limit"))

;; Built-in sealed keys (never exported to LLM JSON; any patch referencing them is rejected!).
(def +causal-sealed-json-keys+
  '("hard_max_delta_nats"
    "hard_min_d3_severe_bp"
    "eos_escape_excluded"
    "think_never_kills_turn"
    "healthy_zero_perturbation"
    "zero_extra_gpu_waves"))

;; Plane-1 POO `ProtoRecord` covering EXCLUSIVELY the 6 Tier-1 tunable keys.
(def CausalAntiCollapseTunableContract
  (ProtoRecord
    (list
      (list 'damping_margin_nats    ProtoReal    2.0)
      (list 'subspace_ttl_waves     ProtoInteger 3)
      (list 'rolling_d3_moderate_bp ProtoInteger 4800)
      (list 'novel_bigram_min_bp    ProtoInteger 4500)
      (list 'collapse_debt_limit    ProtoInteger 24)
      (list 'think_close_debt_limit ProtoInteger 6))))

;; Declarative JSON Prototype loaded at compile/load time from `specs/causal-anti-collapse-default.json`.
(def CausalAntiCollapseTunableDefaults.
  (let ((p (json-proto CausalAntiCollapseTunableContract
                       "./specs/causal-anti-collapse-default.json")))
    (force-object p)
    p))

;; Tier-2 Sealed Internal Invariant Prototype (pure internal POO object; zero JSON export).
(.def CausalAntiCollapseSealedCore.
  hard-max-delta-nats:        14.0
  hard-min-d3-severe-bp:      3800
  eos-escape-excluded?:       #t
  think-never-kills?:         #t
  healthy-zero-perturb?:      #t
  zero-extra-gpu-waves?:      #t)

;; Unified Two-Tier POO Policy Prototype composition.
(.def (CausalAntiCollapsePolicySpec. self [CausalAntiCollapseTunableDefaults. CausalAntiCollapseSealedCore.])
  policy-id: 'causal-anti-collapse-two-tier-default)

;; Bit-identical to Lean 4 `tunableEnvelopeAdmissible`.
(def (causal-policy-tunable-admissible?
       (damping-margin-nats : :flonum)
       (subspace-ttl-waves : :fixnum)
       (rolling-d3-moderate-bp : :fixnum)
       (novel-bigram-min-bp : :fixnum)
       (collapse-debt-limit : :fixnum)
       (think-close-debt-limit : :fixnum)) => :boolean
  (and (flfinite? damping-margin-nats)
       (fl>= damping-margin-nats 0.5)
       (fl<= damping-margin-nats 4.0)
       (fx>= subspace-ttl-waves 1)
       (fx<= subspace-ttl-waves 6)
       (fx>= rolling-d3-moderate-bp 3800)
       (fx<= rolling-d3-moderate-bp 5500)
       (fx>= novel-bigram-min-bp 3500)
       (fx<= novel-bigram-min-bp 6000)
       (fx>= collapse-debt-limit 12)
       (fx<= collapse-debt-limit 36)
       (fx>= think-close-debt-limit 4)
       (fx<= think-close-debt-limit 12)))

(def (%build-default-policy) => causal-anti-collapse-policy
  (let* ((p   (force-object CausalAntiCollapsePolicySpec.))
         (dm  (exact->inexact (.@ p damping_margin_nats)))
         (ttl (:- (.@ p subspace_ttl_waves) :fixnum))
         (d3m (:- (.@ p rolling_d3_moderate_bp) :fixnum))
         (nbi (:- (.@ p novel_bigram_min_bp) :fixnum))
         (dbl (:- (.@ p collapse_debt_limit) :fixnum))
         (thl (:- (.@ p think_close_debt_limit) :fixnum)))
    (unless (causal-policy-tunable-admissible? dm ttl d3m nbi dbl thl)
      (error "CausalAntiCollapsePolicySpec.: default JSON violates formal safety envelope"))
    (make-causal-anti-collapse-policy
      dm ttl d3m nbi dbl thl
      (exact->inexact (.@ CausalAntiCollapseSealedCore. hard-max-delta-nats))
      (:- (.@ CausalAntiCollapseSealedCore. hard-min-d3-severe-bp) :fixnum)
      (and (.@ CausalAntiCollapseSealedCore. eos-escape-excluded?) #t)
      (and (.@ CausalAntiCollapseSealedCore. think-never-kills?) #t)
      (and (.@ CausalAntiCollapseSealedCore. healthy-zero-perturb?) #t)
      (and (.@ CausalAntiCollapseSealedCore. zero-extra-gpu-waves?) #t)
      0)))

;; Single SRFI-230 wait-free atomic snapshot box (0 locks, < 50 ns hot-path read!).
(def %active-causal-policy-box (make-atomic-box (%build-default-policy)))
(def %policy-patches-accepted  (make-atomic-fxbox 0))
(def %policy-patches-rejected  (make-atomic-fxbox 0))

(def (current-causal-anti-collapse-policy) => causal-anti-collapse-policy
  (:- (atomic-box-ref %active-causal-policy-box (memory-order acquire))
      causal-anti-collapse-policy))

(def (causal-policy-reset-default!) => causal-anti-collapse-policy
  (let ((p (%build-default-policy)))
    (atomic-box-set! %active-causal-policy-box p (memory-order release))
    p))

;; Strictly capability-filtered Tier-1 projection for LLM / adaptive controller.
;; Proved in Lean 4 (`tunable_projection_leaks_zero_sealed_fields`):
;; ZERO sealed invariant keys ever appear in the returned hash or JSON string.
(def (causal-policy-project-tunable-hash
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy)))
  (using (p pol :- causal-anti-collapse-policy)
    (hash
      ("tunable"
       (hash
         ("damping_margin_nats"    p.damping-margin-nats)
         ("subspace_ttl_waves"     p.subspace-ttl-waves)
         ("rolling_d3_moderate_bp" p.rolling-d3-moderate-bp)
         ("novel_bigram_min_bp"    p.novel-bigram-min-bp)
         ("collapse_debt_limit"    p.collapse-debt-limit)
         ("think_close_debt_limit" p.think-close-debt-limit)))
      ("bounds"
       (hash
         ("damping_margin_nats"    (list 0.5 4.0))
         ("subspace_ttl_waves"     (list 1 6))
         ("rolling_d3_moderate_bp" (list 3800 5500))
         ("novel_bigram_min_bp"    (list 3500 6000))
         ("collapse_debt_limit"    (list 12 36))
         ("think_close_debt_limit" (list 4 12))))
      ("policy_epoch" p.policy-epoch))))

(def %policy-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (causal-policy-project-tunable-json
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))) => :string
  (json->string (causal-policy-project-tunable-hash pol)))

(def (%key->string k) => :string
  (cond
    ((string? k) k)
    ((symbol? k) (symbol->string k))
    (else "")))

(def (%reject-patch! reason)
  (atomic-fxbox-fetch-add! %policy-patches-rejected 1 (memory-order relaxed))
  (values #f reason))

;; All-or-nothing capability-validated JSON patch injection into SRFI-230 atomic snapshot.
;; Accepts either a JSON string or a hash-table (`{"damping_margin_nats": 2.5, ...}`).
;; Proved in Lean 4 (`sealed_invariants_immutable_under_arbitrary_json_patch`):
;;   1. ANY reference to a sealed or unknown key is strictly rejected (`0` silent pass-through).
;;   2. ANY value outside its formal envelope or wrong type is strictly rejected.
;;   3. Sealed internal invariants (`hard-max-delta-nats`, `hard-min-d3-severe-bp`,
;;      `eos-escape-excluded?`, `think-never-kills?`, `healthy-zero-perturb?`,
;;      `zero-extra-gpu-waves?`) are unconditionally copied verbatim from the sealed core.
(def (causal-policy-apply-json-patch! patch-input)
  (let ((ht (cond
              ((hash-table? patch-input) patch-input)
              ((string? patch-input)
               (with-catch (lambda (_e) #f)
                           (lambda ()
                             (string->json patch-input %policy-json-read-opts))))
              (else #f))))
    (if (not (hash-table? ht))
      (%reject-patch! 'invalid-json-object)
      (let* ((cur  (current-causal-anti-collapse-policy))
             (dm   (causal-anti-collapse-policy-damping-margin-nats cur))
             (ttl  (causal-anti-collapse-policy-subspace-ttl-waves cur))
             (d3m  (causal-anti-collapse-policy-rolling-d3-moderate-bp cur))
             (nbi  (causal-anti-collapse-policy-novel-bigram-min-bp cur))
             (dbl  (causal-anti-collapse-policy-collapse-debt-limit cur))
             (thl  (causal-anti-collapse-policy-think-close-debt-limit cur))
             (err  #f))
        (hash-for-each
          (lambda (rk v)
            (unless err
              (let ((k (%key->string rk)))
                (cond
                  ((member k +causal-sealed-json-keys+)
                   (set! err 'sealed-key-forbidden))
                  ((not (member k +causal-tunable-json-keys+))
                   (set! err 'unknown-key-rejected))
                  ((string=? k "damping_margin_nats")
                   (if (and (real? v) (finite? v))
                     (set! dm (exact->inexact v))
                     (set! err 'invalid-type-damping-margin)))
                  ((string=? k "subspace_ttl_waves")
                   (if (fixnum? v)
                     (set! ttl v)
                     (set! err 'invalid-type-subspace-ttl)))
                  ((string=? k "rolling_d3_moderate_bp")
                   (if (fixnum? v)
                     (set! d3m v)
                     (set! err 'invalid-type-d3-moderate)))
                  ((string=? k "novel_bigram_min_bp")
                   (if (fixnum? v)
                     (set! nbi v)
                     (set! err 'invalid-type-novel-bigram)))
                  ((string=? k "collapse_debt_limit")
                   (if (fixnum? v)
                     (set! dbl v)
                     (set! err 'invalid-type-collapse-debt)))
                  ((string=? k "think_close_debt_limit")
                   (if (fixnum? v)
                     (set! thl v)
                     (set! err 'invalid-type-think-close-debt)))))))
          ht)
        (cond
          (err (%reject-patch! err))
          ((not (causal-policy-tunable-admissible? dm ttl d3m nbi dbl thl))
           (%reject-patch! 'out-of-envelope))
          (else
           ;; Construct new immutable policy preserving ALL Tier-2 sealed invariants verbatim.
           (let ((nxt (make-causal-anti-collapse-policy
                        dm ttl d3m nbi dbl thl
                        (causal-anti-collapse-policy-hard-max-delta-nats cur)
                        (causal-anti-collapse-policy-hard-min-d3-severe-bp cur)
                        (causal-anti-collapse-policy-eos-escape-excluded? cur)
                        (causal-anti-collapse-policy-think-never-kills? cur)
                        (causal-anti-collapse-policy-healthy-zero-perturb? cur)
                        (causal-anti-collapse-policy-zero-extra-gpu-waves? cur)
                        (fx+ (causal-anti-collapse-policy-policy-epoch cur) 1))))
             (atomic-box-set! %active-causal-policy-box nxt (memory-order release))
             (atomic-fxbox-fetch-add! %policy-patches-accepted 1 (memory-order relaxed))
             (values #t 'accepted))))))))

;; Coherence gate (`pre_collapse_self_adaptation_and_coherence_gated_json_patch`):
;; LLM-proposed JSON patches are ONLY admissible while the model is coherent
;; (`rolling-d3-bp >= 5500` AND `recent32-d3-bp >= 5500`). Once collapsed, LLM patch
;; authority is mathematically revoked (`'coherence-gate-revoked`).
(def (causal-policy-coherent-for-llm-patch?
       (rolling-d3-bp : :fixnum)
       (recent32-d3-bp : :fixnum)) => :boolean
  (and (fx>= rolling-d3-bp 5500)
       (fx>= recent32-d3-bp 5500)))

(def (causal-policy-apply-coherent-json-patch!
       patch-input
       (rolling-d3-bp : :fixnum)
       (recent32-d3-bp : :fixnum))
  (if (not (causal-policy-coherent-for-llm-patch? rolling-d3-bp recent32-d3-bp))
    (%reject-patch! 'coherence-gate-revoked)
    (causal-policy-apply-json-patch! patch-input)))

;; Bounded online pre-collapse self-adjustment of `damping_margin_nats` within `[0.5, 4.0]`:
;; tightens proactively on pre-collapse tendency BEFORE history corrupts, and relaxes
;; smoothly back toward the policy nominal margin when healthy.
(def (causal-policy-self-adapt-margin
       (cur-margin : :flonum)
       (regime : :symbol)
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))) => :flonum
  (let ((nom (causal-anti-collapse-policy-damping-margin-nats pol)))
    (cond
      ((eq? regime 'healthy)
       (cond
         ((fl> cur-margin nom) (flmax nom (fl- cur-margin 0.25)))
         ((fl< cur-margin nom) (flmin nom (fl+ cur-margin 0.25)))
         (else nom)))
      ((eq? regime 'pre-collapse-tendency)
       (flmin 4.0 (flmax 0.5 (fl+ cur-margin 0.40))))
      (else
       (flmin 4.0 (flmax 0.5 (fl+ cur-margin 0.60)))))))

;; Pure descriptor tuples `(key kind lo hi default)` for zero-cycle registration into
;; `Runtime.config`'s decoupled `adaptive-policy-envelope` registry.
(def (causal-policy-tunable-field-tuples
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))) => :list
  (using (p pol :- causal-anti-collapse-policy)
    (list (list "damping_margin_nats"    'flonum 0.5  4.0  p.damping-margin-nats)
          (list "subspace_ttl_waves"     'fixnum 1    6    p.subspace-ttl-waves)
          (list "rolling_d3_moderate_bp" 'fixnum 3800 5500 p.rolling-d3-moderate-bp)
          (list "novel_bigram_min_bp"    'fixnum 3500 6000 p.novel-bigram-min-bp)
          (list "collapse_debt_limit"    'fixnum 12   36   p.collapse-debt-limit)
          (list "think_close_debt_limit" 'fixnum 4    12   p.think-close-debt-limit))))

;; Bit-identical to Lean 4 `siliconAdaptiveDeltaMilli`:
;; computes silicon-adaptive damping from live `LogitEntropySensor` `min-margin` +
;; Tier-1 tunable `damping_margin_nats`, strictly clamped by Tier-2 sealed `hard-max-delta-nats`.
(def (causal-policy-adaptive-delta
       (stagnant? : :boolean)
       (silicon-min-margin : :flonum)
       (pol : causal-anti-collapse-policy := (current-causal-anti-collapse-policy))
       margin-override: (margin-ov #f)) => :flonum
  (if (not stagnant?)
    0.0
    (using (p pol :- causal-anti-collapse-policy)
      (let* ((base-m (if (and (flfinite? silicon-min-margin) (fl> silicon-min-margin 0.0))
                       silicon-min-margin
                       p.hard-max-delta-nats))
             (eff-m  (if (and (flonum? margin-ov) (flfinite? margin-ov))
                       (flmin 4.0 (flmax 0.5 margin-ov))
                       p.damping-margin-nats))
             (cand   (fl+ base-m eff-m)))
        (flmax 0.0 (flmin p.hard-max-delta-nats cand))))))

(def (causal-policy-patch-stats) => :list
  (let ((p (current-causal-anti-collapse-policy)))
    (list (cons 'policy-epoch     (causal-anti-collapse-policy-policy-epoch p))
          (cons 'patches-accepted (atomic-fxbox-ref %policy-patches-accepted (memory-order acquire)))
          (cons 'patches-rejected (atomic-fxbox-ref %policy-patches-rejected (memory-order acquire))))))
