;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/objects
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Authoritative First-Class Top-Level Runtime Component & POO Prototype
;;; (< 400 LOC, composing `RateDistortionContractMixin.`, `ThermodynamicContinuumMixin.`,
;;;  `ConceptManifoldContractMixin.`, and `BeyondTransformerEnvelopeMixin.` from
;;;  `Std.Contracts` with `component-laws-and-telemetry.ss`):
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
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
                 ConceptManifoldContractMixin.
                 BeyondTransformerEnvelopeMixin.)
        "./types.ss"
        "./component-laws-and-telemetry.ss")

(export
  (import: "./component-laws-and-telemetry.ss")

  ;; Interface
  BeyondTransformerComponentIface
  BeyondTransformerComponentIface?
  BeyondTransformerComponentIface-create-session
  BeyondTransformerComponentIface-observe-wave!
  BeyondTransformerComponentIface-certify-depth-exit!
  BeyondTransformerComponentIface-metrics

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
;; 1. Policy & Per-Turn Session Management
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
;; 2. Live Wave Evaluation (`WY-Fold` Convergence / Spin-Loop Halting) & MCDE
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
;; 3. Concrete `BeyondTransformerComponentIface` & POO Prototype Composing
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
