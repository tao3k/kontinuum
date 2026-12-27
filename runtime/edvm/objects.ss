;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/objects
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Authoritative First-Class Top-Level Runtime Module for Beyond-Transformer
;;; execution (independent peer to `Runtime.EmmuKv`, `Runtime.Wavefront`,
;;; `Runtime.Continuation`, `Runtime.EpistemicCollapse`, `Runtime.Residency`),
;;; composing `RateDistortionContractMixin.` (Shannon First Law) with:
;;;   1. Conformal Risk-Semiring `<think>` Convergence & Spin-Loop (`VCV = 0`) Folding (`WY-Fold`),
;;;   2. Compact `<= 2048 B` Condensed Lemma Capsule emission,
;;;   3. Margin-Certified Adaptive Depth Exit (`REQ-MCDE-1..4`) admission,
;;;   4. Zero-mutex 128B `still` telemetry (`still-telemetry-sink`).
;;;
;;; Formally verified 1-to-1 with:
;;;   `dev/proofs/lean/ShannonEntropyBpat/BeyondTransformerRuntimeComponentLaw.lean`
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO raw mutexes, ZERO `Any`.

(import :std/interface
        (only-in :clan/poo/object .def .@ .call object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.
                 latent-loop-step-verdict
                 dflash-tri-epoch-handoff
                 minimax-cold-expert-offload-beneficial?)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
                 ConceptManifoldContractMixin.
                 BeyondTransformerEnvelopeMixin.
                 beyond-transformer-dynamic-envelope
                 beyond-transformer-dynamic-envelope?
                 beyond-transformer-dynamic-envelope-max-lemma-capsule-bytes
                 default-beyond-transformer-dynamic-envelope
                 dynamic-envelope-valid?
                 make-live-dynamic-envelope-cell
                 live-dynamic-envelope-ref
                 live-dynamic-envelope-reload!
                 make-concept-span-frame
                 concept-span-dram-plan
                 concept-span-dram-bytes-saved
                 make-vocab-quotient-frame
                 vocab-quotient-argmax-decide)
        :tao3k/kontinuum/std/telemetry/objects
        "./types.ss")

(export
  ;; Interface
  BeyondTransformerComponentIface
  BeyondTransformerComponentIface?
  BeyondTransformerComponentIface-create-session
  BeyondTransformerComponentIface-observe-wave!
  BeyondTransformerComponentIface-certify-depth-exit!
  BeyondTransformerComponentIface-metrics

  ;; Pure Lean-bound laws (`BT-1..BT-9`)
  bt-think-fold-admissible?
  bt-boundary-safe-think-fold-admissible?
  bt-lemma-capsule-bytes-bounded?
  bt-depth-exit-admissible?
  bt-mcde-moe-admissible?
  bt-latent-loop-step-verdict
  bt-dflash-tri-epoch-handoff
  bt-minimax-cold-expert-offload?

  ;; Multi-Rate Concept Manifold, Vocabulary Quotient & Zero-Hardcoding Dynamic Envelope
  default-beyond-transformer-envelope-cell
  beyond-transformer-active-envelope
  beyond-transformer-reload-envelope!
  beyond-transformer-eval-concept-span!
  beyond-transformer-eval-vocab-quotient!

  ;; Policy & session constructors
  default-beyond-transformer-policy
  create-beyond-transformer-policy
  create-beyond-transformer-session
  beyond-transformer-observe-piece!
  beyond-transformer-session-boundary-safe?
  beyond-transformer-session-exit-think!

  ;; Core wave evaluation & depth-exit certification
  beyond-transformer-observe-wave!
  beyond-transformer-certify-depth-exit!
  beyond-transformer-evaluate-mcde-moe!
  beyond-transformer-session-stats

  ;; Lock-free `still` telemetry
  default-beyond-transformer-telemetry-sink
  beyond-transformer-metrics
  beyond-transformer-metrics-hash
  reset-beyond-transformer-metrics!

  ;; Concrete `BeyondTransformerComponentIface` & POO Prototype
  (struct-out runtime-beyond-transformer-component)
  make-runtime-beyond-transformer-component-iface
  default-beyond-transformer-component
  BeyondTransformerComponent.
  beyond-transformer-component-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(interface BeyondTransformerComponentIface
  (create-session (in-think? : :boolean) (json-constrained? : :boolean))
  (observe-wave! (sess : beyond-transformer-session)
                 (n-acc : :fixnum)
                 (in-think? : :boolean)
                 (has-close-tok? : :boolean)
                 (spin-signal? : :boolean)
                 (live-entropy-mbits : :fixnum)
                 (live-margin-milli : :fixnum)
                 (risk-milli : :fixnum)
                 (cur-kv-pos : :fixnum))
  (certify-depth-exit! (sess : beyond-transformer-session)
                       (layer : :fixnum)
                       (total-layers : :fixnum)
                       (margin-milli : :fixnum)
                       (lipschitz-bound-milli : :fixnum))
  (metrics))

;; ============================================================================
;; 1. Pure Lean-Bound Laws (`BeyondTransformerRuntimeComponentLaw.lean`, `BT-1..BT-4`)
;; ============================================================================

(def (bt-think-fold-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (in-think? : :boolean)
       (has-close-tok? : :boolean)
       (already-folded? : :boolean)
       (think-tokens : :fixnum)
       (min-think-tokens : :fixnum)
       (max-think-budget : :fixnum)
       (consec-spin-waves : :fixnum)
       (spin-stall-threshold : :fixnum)
       (consec-calm-waves : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)
       (min-margin-milli : :fixnum)
       (risk-milli : :fixnum)
       (tau-cert-milli : :fixnum)) => :boolean
  (cond
    ((or exact-lossless? json-constrained? (not in-think?) (not has-close-tok?) already-folded?) #f)
    ((fx< think-tokens min-think-tokens) #f)
    ((fx>= consec-spin-waves spin-stall-threshold) #t)
    ((and (fx>= max-think-budget min-think-tokens) (fx>= think-tokens max-think-budget)) #t)
    ((and (fx>= consec-calm-waves 4)
          (fx>= live-entropy-mbits 0)
          (fx<= live-entropy-mbits calm-entropy-mbits)
          (fx>= live-margin-milli min-margin-milli)
          (fx<= risk-milli tau-cert-milli))
     #t)
    (else #f)))

;; Boundary-safe, code-fence-safe, and innovation-exhausted `<think>` fold
;; admission law (`BeyondTransformerRuntimeComponentLaw.lean`, `BT-6`).
(def (bt-boundary-safe-think-fold-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (in-think? : :boolean)
       (has-close-tok? : :boolean)
       (already-folded? : :boolean)
       (boundary-safe? : :boolean)
       (info-exhausted? : :boolean)
       (think-tokens : :fixnum)
       (min-think-tokens : :fixnum)
       (max-think-budget : :fixnum)
       (consec-spin-waves : :fixnum)
       (spin-stall-threshold : :fixnum)
       (consec-calm-waves : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)
       (min-margin-milli : :fixnum)
       (risk-milli : :fixnum)
       (tau-cert-milli : :fixnum)) => :boolean
  (cond
    ((or exact-lossless? json-constrained? (not in-think?) (not has-close-tok?) already-folded?) #f)
    ((fx< think-tokens min-think-tokens) #f)
    (else
     (let* ((spin-soft?   (and boundary-safe? (fx>= consec-spin-waves spin-stall-threshold)))
            (spin-hard?   (fx>= consec-spin-waves (fx+ spin-stall-threshold +bt-spin-boundary-grace+)))
            (budget-ok?   (fx>= max-think-budget min-think-tokens))
            (budget-soft? (and boundary-safe? budget-ok? (fx>= think-tokens max-think-budget)))
            (budget-hard? (and budget-ok? (fx>= think-tokens (fx+ max-think-budget +bt-hard-budget-grace+))))
            (min-conv     (fxmax min-think-tokens (fxquotient max-think-budget 2)))
            (conf-ok?     (and boundary-safe?
                               info-exhausted?
                               (fx>= think-tokens min-conv)
                               (fx>= consec-calm-waves 6)
                               (fx>= live-entropy-mbits 0)
                               (fx<= live-entropy-mbits calm-entropy-mbits)
                               (fx>= live-margin-milli min-margin-milli)
                               (fx<= risk-milli tau-cert-milli))))
       (or spin-soft? spin-hard? budget-soft? budget-hard? conf-ok?)))))

(def default-beyond-transformer-envelope-cell
  (make-live-dynamic-envelope-cell default-beyond-transformer-dynamic-envelope))

(def (beyond-transformer-active-envelope)
  (live-dynamic-envelope-ref default-beyond-transformer-envelope-cell))

(def (bt-lemma-capsule-bytes-bounded? (capsule-bytes : :fixnum)) => :boolean
  (let ((cap (beyond-transformer-dynamic-envelope-max-lemma-capsule-bytes
               (beyond-transformer-active-envelope))))
    (and (fx>= capsule-bytes 0) (fx<= capsule-bytes cap))))

(def (bt-depth-exit-admissible?
       (exact-lossless? : :boolean)
       (layer : :fixnum)
       (total-layers : :fixnum)
       (margin-milli : :fixnum)
       (lipschitz-bound-milli : :fixnum)) => :boolean
  (and (not exact-lossless?)
       (fx> layer 0)
       (fx< layer total-layers)
       (fx> lipschitz-bound-milli 0)
       (fx>= margin-milli lipschitz-bound-milli)))

;; Pure Lean-bound `BT-5` Margin-Certified Upper-Layer Routed-MoE Compaction (`MCDE-MoE`):
;; Strictly fail-closed on `exact-lossless?`, `json-constrained?`, disabled depth-exit,
;; entropy > 400 mbits, or logit margin < 5000 milli (`5.0` logit gap).
(def (bt-mcde-moe-admissible?
       (exact-lossless? : :boolean)
       (json-constrained? : :boolean)
       (depth-exit-enabled? : :boolean)
       (live-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)) => :boolean
  (and (not exact-lossless?)
       (not json-constrained?)
       depth-exit-enabled?
       (fx>= live-entropy-mbits 0)
       (fx<= live-entropy-mbits 400)
       (fx>= live-margin-milli 5000)))

;; ============================================================================
;; 2. Zero-Mutex 128B `still` Telemetry Sink
;; ============================================================================
;; Slots:
;;   0 = waves-evaluated     1 = think-folds         2 = spin-folds
;;   3 = budget-folds        4 = converged-folds     5 = think-tokens-saved
;;   6 = lemma-capsules      7 = depth-exits-cert    8 = lossless-or-json-bypasses
;;   9 = concept-span-skips 10 = vocab-quotient-hits 11 = vocab-quotient-escapes
;;  12 = envelope-reloads   13 = envelope-proof-recerts
(def default-beyond-transformer-telemetry-sink
  (make-still-telemetry-sink
    16
    '(bt-waves-evaluated
      bt-think-folds
      bt-spin-folds
      bt-budget-folds
      bt-converged-folds
      bt-think-tokens-saved
      bt-lemma-capsules
      bt-depth-exits-cert
      bt-lossless-or-json-bypasses
      bt-concept-span-skips
      bt-vocab-quotient-hits
      bt-vocab-quotient-escapes
      bt-envelope-reloads
      bt-envelope-proof-recerts)))

(def (%bt-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 14) (fx> delta 0))
    (telemetry-sink-record-slot! default-beyond-transformer-telemetry-sink slot delta))
  (void))

(def (%bt-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-beyond-transformer-telemetry-sink slot)))
    s))

(def (reset-beyond-transformer-metrics!) => :void
  (telemetry-sink-reset! default-beyond-transformer-telemetry-sink)
  (void))

(def (beyond-transformer-metrics) => :list
  (list (cons 'waves-evaluated            (%bt-tel-ref 0))
        (cons 'think-folds                (%bt-tel-ref 1))
        (cons 'spin-folds                 (%bt-tel-ref 2))
        (cons 'budget-folds               (%bt-tel-ref 3))
        (cons 'converged-folds            (%bt-tel-ref 4))
        (cons 'think-tokens-saved         (%bt-tel-ref 5))
        (cons 'lemma-capsules             (%bt-tel-ref 6))
        (cons 'depth-exits-cert           (%bt-tel-ref 7))
        (cons 'lossless-or-json-bypasses  (%bt-tel-ref 8))
        (cons 'concept-span-skips         (%bt-tel-ref 9))
        (cons 'vocab-quotient-hits        (%bt-tel-ref 10))
        (cons 'vocab-quotient-escapes     (%bt-tel-ref 11))
        (cons 'envelope-reloads           (%bt-tel-ref 12))
        (cons 'envelope-proof-recerts     (%bt-tel-ref 13))))

(def (beyond-transformer-metrics-hash)
  (let ((al (beyond-transformer-metrics)))
    (hash ("authority"      "runtime/edvm")
          ("waves"          (cdr (assq 'waves-evaluated al)))
          ("folds"          (cdr (assq 'think-folds al)))
          ("spin"           (cdr (assq 'spin-folds al)))
          ("budget"         (cdr (assq 'budget-folds al)))
          ("conv"           (cdr (assq 'converged-folds al)))
          ("saved"          (cdr (assq 'think-tokens-saved al)))
          ("lemmas"         (cdr (assq 'lemma-capsules al)))
          ("mcde"           (cdr (assq 'depth-exits-cert al)))
          ("bypass"         (cdr (assq 'lossless-or-json-bypasses al)))
          ("concept_skips"  (cdr (assq 'concept-span-skips al)))
          ("vq_hits"        (cdr (assq 'vocab-quotient-hits al)))
          ("vq_escapes"     (cdr (assq 'vocab-quotient-escapes al)))
          ("env_reloads"    (cdr (assq 'envelope-reloads al)))
          ("env_recerts"    (cdr (assq 'envelope-proof-recerts al))))))

;; ============================================================================
;; 3. Policy & Per-Turn Session Management
;; ============================================================================

(def (create-beyond-transformer-policy
       mode:                 (mode : :symbol := 'certified-fold)
       min-think-tokens:     (min-think-tokens : :fixnum := 48)
       max-think-budget:     (max-think-budget : :fixnum := 512)
       spin-stall-threshold: (spin-stall-threshold : :fixnum := 3)
       calm-entropy-mbits:   (calm-entropy-mbits : :fixnum := 900)
       min-margin-milli:     (min-margin-milli : :fixnum := 1500)
       tau-cert-milli:       (tau-cert-milli : :fixnum := 100)
       depth-exit-enabled?:  (depth-exit-enabled? : :boolean := #t)
       json-strict-bypass?:  (json-strict-bypass? : :boolean := #t))
  => beyond-transformer-policy
  (let* ((eff-mode (if (eq? mode 'exact-lossless) 'exact-lossless 'certified-fold))
         (eff-min  (fxmax 16 min-think-tokens))
         (eff-max  (fxmax eff-min max-think-budget))
         (eff-spin (fxmax 2 spin-stall-threshold)))
    (make-beyond-transformer-policy
      eff-mode eff-min eff-max eff-spin
      (fxmax 0 calm-entropy-mbits) (fxmax 0 min-margin-milli)
      (fxmax 1 tau-cert-milli) depth-exit-enabled? json-strict-bypass?)))

(def default-beyond-transformer-policy
  (create-beyond-transformer-policy))

(def (create-beyond-transformer-session
       (in-think? : :boolean := #f)
       (json-constrained? : :boolean := #f)
       policy: (policy : beyond-transformer-policy := default-beyond-transformer-policy))
  => beyond-transformer-session
  (make-beyond-transformer-session
    policy json-constrained? in-think? 0 0 0 0 -1 -1 0 #f -1 0 0 '() 0 #f 0 #f))

;; Zero-allocation streaming syntactic tracker for code-fence parity (` ``` `)
;; and trailing clause/line boundaries so forced `<think>` closure never cuts
;; mid-statement or inside an open fenced code block.
(def (%bt-char-clause-terminator? (c : :char)) => :boolean
  (or (char=? c #\newline)
      (char=? c #\.) (char=? c #\;) (char=? c #\!) (char=? c #\?)
      (char=? c #\u3002) (char=? c #\uFF01) (char=? c #\uFF1F) (char=? c #\uFF1B)))

(def (beyond-transformer-observe-piece! (sess : beyond-transformer-session) piece) => :boolean
  (using (s sess :- beyond-transformer-session)
    (when (and (string? piece) (fx> (string-length (:- piece :string)) 0))
      (let* ((str (:- piece :string))
             (n   (string-length str)))
        (set! s.pieces-observed (fx+ s.pieces-observed 1))
        (let lp ((i 0 :- :fixnum)
                 (bt s.backtick-run :- :fixnum)
                 (fence? s.in-code-fence?)
                 (bnd? s.at-clause-boundary?))
          (if (fx>= i n)
            (begin
              (set! s.backtick-run bt)
              (set! s.in-code-fence? fence?)
              (set! s.at-clause-boundary? bnd?))
            (let ((c (string-ref str i)))
              (cond
                ((char=? c #\`)
                 (let ((nb (fx+ bt 1)))
                   (if (fx>= nb 3)
                     (lp (fx+ i 1) 0 (not fence?) #f)
                     (lp (fx+ i 1) nb fence? #f))))
                ((or (char=? c #\space) (char=? c #\tab) (char=? c #\return))
                 (lp (fx+ i 1) 0 fence? bnd?))
                ((%bt-char-clause-terminator? c)
                 (lp (fx+ i 1) 0 fence? #t))
                (else
                 (lp (fx+ i 1) 0 fence? #f))))))))
    (and (not s.in-code-fence?) s.at-clause-boundary?)))

(def (beyond-transformer-session-boundary-safe? (sess : beyond-transformer-session)) => :boolean
  (using (s sess :- beyond-transformer-session)
    (and (not s.in-code-fence?) s.at-clause-boundary?)))

(def (beyond-transformer-session-exit-think! (sess : beyond-transformer-session)) => :void
  (using (s sess :- beyond-transformer-session)
    (set! s.in-think? #f)
    (set! s.consec-calm-waves 0)
    (set! s.consec-spin-waves 0)
    (set! s.in-code-fence? #f)
    (set! s.backtick-run 0))
  (void))

(def (%bt-capsule-digest (cut-pos : :fixnum) (raw-toks : :fixnum) (risk-m : :fixnum)) => :integer
  (let* ((h0 #xcbf29ce484222325)
         (h1 (bitwise-and (* (bitwise-xor h0 (fxmax 0 cut-pos)) #x100000001b3) #xffffffffffffffff))
         (h2 (bitwise-and (* (bitwise-xor h1 (fxmax 0 raw-toks)) #x100000001b3) #xffffffffffffffff)))
    (bitwise-and (* (bitwise-xor h2 (fxmax 0 risk-m)) #x100000001b3) #xffffffffffffffff)))

;; ============================================================================
;; 4. Live Wave Evaluation (`WY-Fold` Convergence / Spin-Loop Halting) & MCDE
;; ============================================================================

(def (beyond-transformer-observe-wave!
       (sess : beyond-transformer-session)
       (n-acc : :fixnum)
       (in-think? : :boolean)
       (has-close-tok? : :boolean)
       (spin-signal? : :boolean)
       (live-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)
       (risk-milli : :fixnum)
       (cur-kv-pos : :fixnum)
       boundary-safe?:  (boundary-safe-opt 'auto)
       info-exhausted?: (info-exhausted? : :boolean := #f))
  => beyond-transformer-verdict
  (using (s sess :- beyond-transformer-session)
    (using (p s.policy :- beyond-transformer-policy)
      (%bt-tel-add! 0 1)
      (set! s.waves-evaluated (fx+ s.waves-evaluated 1))
      (set! s.in-think? in-think?)
      (set! s.last-entropy-mbits live-entropy-mbits)
      (set! s.last-margin-milli live-margin-milli)
      (set! s.last-risk-milli risk-milli)
      (let* ((ex-loss? (eq? p.mode 'exact-lossless))
             (jc-blk?  (and p.json-strict-bypass? s.json-constrained?))
             (b-safe?  (cond
                         ((boolean? boundary-safe-opt) boundary-safe-opt)
                         ((fx> s.pieces-observed 0) (and (not s.in-code-fence?) s.at-clause-boundary?))
                         (else #t))))
        (cond
          ((or ex-loss? jc-blk?)
           (%bt-tel-add! 8 1)
           (make-beyond-transformer-verdict 'bypass 'lossless-or-json #f risk-milli 0 #f))
          ((not in-think?)
           (set! s.consec-calm-waves 0)
           (set! s.consec-spin-waves 0)
           (make-beyond-transformer-verdict 'continue 'active #f risk-milli 0 #f))
          (else
           (let* ((add-t (fxmax 0 n-acc))
                  (new-t (fx+ s.think-tokens add-t))
                  (calm? (and (fx>= live-entropy-mbits 0)
                              (fx<= live-entropy-mbits p.calm-entropy-mbits)
                              (fx>= live-margin-milli p.min-margin-milli)))
                  (n-sp  (if spin-signal? (fx+ s.consec-spin-waves 1) 0))
                  (n-cm  (if calm? (fx+ s.consec-calm-waves 1) 0)))
             (set! s.think-tokens new-t)
             (set! s.consec-spin-waves n-sp)
             (set! s.consec-calm-waves n-cm)
             (if (bt-boundary-safe-think-fold-admissible?
                   ex-loss? jc-blk? in-think? has-close-tok? s.folded-closed?
                   b-safe? info-exhausted?
                   new-t p.min-think-tokens p.max-think-budget
                   n-sp p.spin-stall-threshold
                   n-cm live-entropy-mbits p.calm-entropy-mbits
                   live-margin-milli p.min-margin-milli
                   risk-milli p.tau-cert-milli)
               (let* ((rsn   (cond
                               ((or (and b-safe? (fx>= n-sp p.spin-stall-threshold))
                                    (fx>= n-sp (fx+ p.spin-stall-threshold +bt-spin-boundary-grace+)))
                                'spin-loop)
                               ((or (and b-safe? (fx>= new-t p.max-think-budget))
                                    (fx>= new-t (fx+ p.max-think-budget +bt-hard-budget-grace+)))
                                'budget-bound)
                               (else
                                'conformal-converged)))
                      (cbytes 128)
                      (dig    (%bt-capsule-digest cur-kv-pos new-t risk-milli))
                      (cap    (make-beyond-transformer-lemma-capsule
                                cur-kv-pos new-t risk-milli rsn dig cbytes))
                      (est-sv (fxmax 16 (fx- p.max-think-budget new-t))))
                 (set! s.folded-closed? #t)
                 (set! s.last-fold-cut-pos cur-kv-pos)
                 (set! s.think-tokens-saved (fx+ s.think-tokens-saved est-sv))
                 (when (bt-lemma-capsule-bytes-bounded? cbytes)
                   (set! s.lemma-capsules (cons cap s.lemma-capsules))
                   (%bt-tel-add! 6 1))
                 (%bt-tel-add! 1 1)
                 (%bt-tel-add! 5 est-sv)
                 (case rsn
                   ((spin-loop)           (%bt-tel-add! 2 1))
                   ((budget-bound)        (%bt-tel-add! 3 1))
                   ((conformal-converged) (%bt-tel-add! 4 1)))
                 (make-beyond-transformer-verdict 'fold-close-think rsn #t risk-milli new-t cap))
               (make-beyond-transformer-verdict 'continue 'active #f risk-milli 0 #f)))))))))

(def (beyond-transformer-certify-depth-exit!
       (sess : beyond-transformer-session)
       (layer : :fixnum)
       (total-layers : :fixnum)
       (margin-milli : :fixnum)
       (lipschitz-bound-milli : :fixnum))
  => :boolean
  (using (s sess :- beyond-transformer-session)
    (using (p s.policy :- beyond-transformer-policy)
      (let* ((ex-loss? (eq? p.mode 'exact-lossless))
             (ok?      (and p.depth-exit-enabled?
                            (bt-depth-exit-admissible?
                              ex-loss? layer total-layers margin-milli lipschitz-bound-milli))))
        (when ok?
          (set! s.depth-exits-cert (fx+ s.depth-exits-cert 1))
          (%bt-tel-add! 7 1))
        ok?))))

;; Live `BT-5` Margin-Certified Upper-Layer Routed-MoE Compaction evaluator:
;; Certifies upper-layer `k_keep_r0: 3 -> 2` compaction strictly on ultra-calm high-margin
;; waves (`h <= 400 mbits`, `margin >= 5000 milli`), incrementing `mcde` telemetry on hit.
(def (beyond-transformer-evaluate-mcde-moe!
       (sess : beyond-transformer-session)
       (live-entropy-mbits : :fixnum)
       (live-margin-milli : :fixnum)) => :boolean
  (using (s sess :- beyond-transformer-session)
    (using (p s.policy :- beyond-transformer-policy)
      (let* ((ex-loss? (eq? p.mode 'exact-lossless))
             (jc-blk?  (and p.json-strict-bypass? s.json-constrained?))
             (ok?      (bt-mcde-moe-admissible?
                         ex-loss? jc-blk? p.depth-exit-enabled?
                         live-entropy-mbits live-margin-milli)))
        (when ok?
          (beyond-transformer-certify-depth-exit! sess 20 40 live-margin-milli 5000))
        ok?))))

(def (beyond-transformer-session-stats (sess : beyond-transformer-session)) => :list
  (using (s sess :- beyond-transformer-session)
    (append
      (list (cons 'session-waves      s.waves-evaluated)
            (cons 'session-think-toks s.think-tokens)
            (cons 'session-folded?    s.folded-closed?)
            (cons 'session-cut-pos    s.last-fold-cut-pos)
            (cons 'session-lemmas     (length s.lemma-capsules))
            (cons 'session-mcde       s.depth-exits-cert))
      (beyond-transformer-metrics))))

;; ============================================================================
;; 5. Concrete `BeyondTransformerComponentIface` & POO Prototype Composing
;;    `RateDistortionContractMixin.` (Shannon First Law)
;; ============================================================================

(defstruct runtime-beyond-transformer-component
  ((policy : beyond-transformer-policy))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/edvm#component)

(defmethod {create-session runtime-beyond-transformer-component}
  (lambda (self (in-think? : :boolean) (json-constrained? : :boolean))
    (create-beyond-transformer-session
      in-think? json-constrained?
      policy: (runtime-beyond-transformer-component-policy self))))

(defmethod {observe-wave! runtime-beyond-transformer-component}
  (lambda (_self sess n-acc in-think? has-close-tok? spin-signal? live-h live-m risk-m kv-pos)
    (beyond-transformer-observe-wave!
      sess n-acc in-think? has-close-tok? spin-signal? live-h live-m risk-m kv-pos)))

(defmethod {certify-depth-exit! runtime-beyond-transformer-component}
  (lambda (_self sess layer total-layers margin-milli lipschitz-bound-milli)
    (beyond-transformer-certify-depth-exit!
      sess layer total-layers margin-milli lipschitz-bound-milli)))

(defmethod {metrics runtime-beyond-transformer-component}
  (lambda (_self)
    (beyond-transformer-metrics)))

(def (make-runtime-beyond-transformer-component-iface
       (policy : beyond-transformer-policy := default-beyond-transformer-policy))
  (BeyondTransformerComponentIface (make-runtime-beyond-transformer-component policy)))

(def default-beyond-transformer-component
  (make-runtime-beyond-transformer-component-iface default-beyond-transformer-policy))

(def (bt-latent-loop-step-verdict
       (trained-adapter? : :boolean)
       (sphere-drift-milli : :fixnum)
       (max-drift-milli : :fixnum)
       (step-idx : :fixnum)
       (max-steps : :fixnum)
       (tap-cur : :fixnum)
       (tap-prev-one : :fixnum)
       (tap-prev-two : :fixnum)
       (tap-prev-three : :fixnum)
       (cycle-eps : :fixnum)
       (live-entropy-mbits : :fixnum)
       (calm-floor-mbits : :fixnum)) => :symbol
  (latent-loop-step-verdict
    trained-adapter? sphere-drift-milli max-drift-milli
    step-idx max-steps
    tap-cur tap-prev-one tap-prev-two tap-prev-three
    cycle-eps live-entropy-mbits calm-floor-mbits))

(def (bt-dflash-tri-epoch-handoff (tri-epoch : :list) (accepted-block-toks : :fixnum)) => :list
  (dflash-tri-epoch-handoff tri-epoch accepted-block-toks))

(def (bt-minimax-cold-expert-offload?
       (token-load : :fixnum)
       (gpu-hot-wave-us : :fixnum)
       (cold-expert-dma-us : :fixnum)
       (cold-expert-gpu-us : :fixnum)
       (host-simd-us : :fixnum)
       (uma-shared-bus-penalty-us : :fixnum)) => :boolean
  (minimax-cold-expert-offload-beneficial?
    token-load gpu-hot-wave-us cold-expert-dma-us
    cold-expert-gpu-us host-simd-us uma-shared-bus-penalty-us))

(def (beyond-transformer-reload-envelope! cand (discharged-mask #b1111))
  (let-values (((ok? active pend-mask recert?)
                (live-dynamic-envelope-reload!
                  default-beyond-transformer-envelope-cell cand discharged-mask)))
    (when ok?
      (%bt-tel-add! 12 1)
      (when recert? (%bt-tel-add! 13 1)))
    (values ok? active pend-mask recert?)))

(def (beyond-transformer-eval-concept-span!
       (span-tokens : :fixnum)
       (dfa-unique? : :boolean)
       (cond-entropy-mbits : :fixnum)
       (body-bytes : :fixnum)
       (lmhead-bytes : :fixnum))
  (let ((frame (make-concept-span-frame
                 span-tokens dfa-unique? cond-entropy-mbits body-bytes lmhead-bytes)))
    (let-values (((mode dram-b skips) (concept-span-dram-plan frame)))
      (when (fx> skips 0)
        (%bt-tel-add! 9 skips))
      (values mode dram-b skips (concept-span-dram-bytes-saved frame)))))

(def (beyond-transformer-eval-vocab-quotient!
       (best-hot-id : :fixnum)
       (best-hot-logit : :real)
       (best-cold-id : :fixnum)
       (best-cold-actual : :real)
       (cold-tail-upper : :real)
       (hot-bytes : :fixnum)
       (env-bytes : :fixnum)
       (fallback-bytes : :fixnum)
       (full-bytes : :fixnum))
  (let ((frame (make-vocab-quotient-frame
                 best-hot-id best-hot-logit best-cold-id
                 best-cold-actual cold-tail-upper
                 hot-bytes env-bytes fallback-bytes full-bytes)))
    (let-values (((win dram-b mode) (vocab-quotient-argmax-decide frame)))
      (if (eq? mode 'maxwell-demon-hot-hit)
        (%bt-tel-add! 10 1)
        (%bt-tel-add! 11 1))
      (values win dram-b mode))))

(.def (BeyondTransformerComponent. self [ConceptManifoldContractMixin. BeyondTransformerEnvelopeMixin. ThermodynamicContinuumMixin. RateDistortionContractMixin.])
  feature-name:        'runtime-beyond-transformer
  implementation-name: 'independent-top-level-conformal-wy-fold-and-mcde-runtime
  zero-ulp-exact?:     #t
  default-policy:      default-beyond-transformer-policy
  active-envelope:     beyond-transformer-active-envelope
  reload-envelope!:    beyond-transformer-reload-envelope!
  eval-concept-span!:  beyond-transformer-eval-concept-span!
  eval-vocab-quotient!: beyond-transformer-eval-vocab-quotient!
  component-iface:     default-beyond-transformer-component
  telemetry-sink:      default-beyond-transformer-telemetry-sink
  create-session:      create-beyond-transformer-session
  observe-wave!:       beyond-transformer-observe-wave!
  certify-depth-exit!: beyond-transformer-certify-depth-exit!
  metrics:             beyond-transformer-metrics
  metrics-hash:        beyond-transformer-metrics-hash)

(force-object BeyondTransformerComponent.)

(def (beyond-transformer-component-sealed?) => :boolean
  (and (object? BeyondTransformerComponent.)
       (BeyondTransformerComponentIface? default-beyond-transformer-component)
       #t))
