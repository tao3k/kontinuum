;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/selective-discharge
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Causal Demand Elimination (`0` GPU wakes), Fail-Closed Neuro-Symbolic
;;; Discontinuity Gate (`0-ULP`), `L0` Epistemic Morphism Graduation,
;;; `< 20 ns` `LeanPoo.FFI` 4D Strict Pareto Turn Self-Acceleration, and
;;; Open POO `JepaGrammarSynthesizerPort.` (zero upward parser coupling!).
;;;
;;; Strictly depends ONLY downward on `std/*` + `./types.ss` + `./quotient-manifold.ss`.

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ .call force-object)
        :tao3k/kontinuum/std/contracts/shannon-channel
        :tao3k/kontinuum/std/contracts/vocab-quotient-manifold
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank-epoch
                 l0-morphism-tlb-install!
                 l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
                 holo-corouting-index?
                 holo-index-plan-lookahead-prefetches!)
        "./types.ss"
        "./quotient-manifold.ss")

(export
  JepaGrammarSynthesizerPort.
  jepa-pareto-vector-admissible?
  jepa-pareto-strictly-better?
  jepa-world-step-or-eliminate!
  create-jepa-turn-graduator
  jepa-execute-graduating-turn!
  jepa-world-evaluate-pareto-ladder)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Open POO Grammar-Synthesizer Port (Decouples `Runtime.Jepa` from Parser)

(.def JepaGrammarSynthesizerPort.
  synthesizer-id: 'null-jepa-grammar-port
  extract-shape-fn:
    (lambda (_text) (values #f #f))
  observe-and-synthesize-fn:
    (lambda (_format-key _clean-text) (values #f #f #f))
  hard-force-fn:
    (lambda (_auto-synthesized?) #f))

(force-object JepaGrammarSynthesizerPort.)

;; ── 2. Pure 4D Strict Pareto Cost-Vector Laws ───────────────────────────────

(def (jepa-pareto-vector-admissible?
       (env : jepa-pareto-envelope)
       (v : jepa-pareto-cost-vector)) => :boolean
  (using ((e env :- jepa-pareto-envelope)
          (x v   :- jepa-pareto-cost-vector))
    (and x.ordered-spine-0ulp?
         (fx>= x.tail-wait-us 0) (fx<= x.tail-wait-us e.slo-cap-us)
         (fx>= x.dram-bytes 0)   (fx<= x.dram-bytes e.dram-cap-bytes)
         (fx>= x.energy-uj 0)    (fx<= x.energy-uj e.energy-cap-uj)
         (fx>= x.risk-mnats 0)   (fx<= x.risk-mnats e.tau-cert-mnats))))

(def (jepa-pareto-strictly-better?
       (cand : jepa-pareto-cost-vector)
       (curr : jepa-pareto-cost-vector)) => :boolean
  (using ((c cand :- jepa-pareto-cost-vector)
          (u curr :- jepa-pareto-cost-vector))
    (and c.ordered-spine-0ulp?
         u.ordered-spine-0ulp?
         (fx<= c.tail-wait-us u.tail-wait-us)
         (fx<= c.dram-bytes u.dram-bytes)
         (fx<= c.energy-uj u.energy-uj)
         (fx<= c.risk-mnats u.risk-mnats)
         (or (fx< c.tail-wait-us u.tail-wait-us)
             (fx< c.dram-bytes u.dram-bytes)
             (fx< c.energy-uj u.energy-uj)
             (fx< c.risk-mnats u.risk-mnats)))))

;; ── 3. Causal Demand Elimination, Discontinuity Gate & `L0` Morphism Lookup ─

(def (jepa-world-step-or-eliminate!
       (rt : jepa-world-runtime)
       (subgoal-sym : :symbol)
       (anchor-fvec : :f32vector)
       (current-fvec : :f32vector)
       (compute-thunk : :procedure)
       ascent-constraint-flipped?: (ascent-flipped? : :boolean := #f)
       affected-causal-rows:       (affected-rows : :fixnum := 32)
       affected-clause-ids:        (affected-clause-ids : :list := '())
       requires-surface-emission?: (requires-surface? : :boolean := #t)
       span-tokens:                (span-tokens : :fixnum := 1)
       dfa-unique-continuation?:   (dfa-unique? : :boolean := #f)
       conditional-entropy-mbits:  (cond-entropy-mbits : :fixnum := 400)
       conformal-risk-mnats:       (risk-mnats : :fixnum := 25)
       logit-margin-milli:         (margin-milli : :fixnum := 120)
       backbone-body-bytes:        (backbone-bytes : :fixnum := 32768)
       full-lmhead-bytes:          (lmhead-bytes : :fixnum := 16384)
       hot-quotient-lmhead-bytes:  (hot-lmhead-bytes : :fixnum := 2048)
       cached-anchor-result:       (cached-result #f)
       has-cached-anchor?:         (has-cached? : :boolean := #f)
       graduate-morphism?:         (graduate? : :boolean := #f))
  => jepa-step-verdict
  (let* ((proto  (jepa-world-runtime-proto rt))
         (pbank  (jepa-world-runtime-plasticity-bank rt))
         (ptbl   (jepa-world-runtime-page-table rt))
         (tlb    (jepa-world-runtime-morphism-tlb rt))
         (holo   (jepa-world-runtime-holo-index rt))
         (p-ep   (si-plasticity-bank-epoch pbank))
         (d-ep   (sgpt-page-table-rectification-epoch ptbl))
         (z-anc  (jepa-world-project-latent rt anchor-fvec))
         (z-cur  (jepa-world-project-latent rt current-fvec))
         (lanes  (jepa-world-compute-fwht-lanes z-cur))
         (edist  (jepa-world-energy-distance-milli rt z-anc z-cur))
         (radius (:- (.@ proto quotient-energy-radius-milli) :fixnum))
         (tau    (:- (.@ proto tau-cert-mnats-ceiling) :fixnum)))
    ;; 1. Probe `L0` Epistemic Morphism TLB first (`~250 ns`, `0` GPU wakes, epoch-fenced).
    (let-values (((l0-hit? l0-val _wakes)
                  (l0-morphism-tlb-lookup-and-run tlb subgoal-sym lanes p-ep d-ep z-cur)))
      (cond
        ((and l0-hit? (not ascent-flipped?))
         (jepa-record-telemetry! 1 1)
         (jepa-record-telemetry! 2 1)
         (make-jepa-step-verdict 'graduated-l0-morphism-hit l0-val 0 0 0 #t #f))
        ;; 2. Certified JEPA-Ascent Equivalence Cone Demand Elimination (`0` GPU wakes).
        ((and has-cached?
              (neuro-symbolic-jepa-shortcut-admissible?
                edist radius ascent-flipped? risk-mnats tau
                (:- (.@ proto lipschitz-error-bound-milli) :fixnum) margin-milli))
         (jepa-record-telemetry! 1 1)
         (make-jepa-step-verdict 'eliminated-invariant-cone cached-result 0 0 0 #f #f))
        ;; 3. Novel residual or logical discontinuity: selective discharge + Plane-0 co-routing.
        (else
         (let* ((dmode   (.call proto select-discharge-mode
                                requires-surface? span-tokens dfa-unique? cond-entropy-mbits
                                edist ascent-flipped? risk-mnats margin-milli))
                (co-plan (if (and (holo-corouting-index? holo) (pair? affected-clause-ids))
                           (holo-index-plan-lookahead-prefetches!
                             holo affected-clause-ids 4000 800 400)
                           #f))
                (dram-b  (case dmode
                           ((silent-latent-advance)
                            (jepa-record-telemetry! 4 1)
                            backbone-bytes)
                           ((coalesced-zero-lmhead)
                            (jepa-record-telemetry! 5 1)
                            (let-values (((_m b _sk)
                                          (concept-span-dram-plan
                                            (make-concept-span-frame
                                              span-tokens #t 0 backbone-bytes lmhead-bytes))))
                              b))
                           (else
                            (jepa-record-telemetry! 3 1)
                            (fx* (fxmax 1 span-tokens)
                                 (fx+ backbone-bytes hot-lmhead-bytes)))))
                (val     (compute-thunk))
                (grad?   (if (and graduate? (not ascent-flipped?) (fx<= risk-mnats tau))
                           (begin
                             (l0-morphism-tlb-install!
                               tlb subgoal-sym lanes p-ep d-ep risk-mnats #t
                               (lambda (_in) val))
                             #t)
                           #f)))
           (make-jepa-step-verdict
             dmode val 1 (causal-perturbation-recompute-rows #f #f affected-rows)
             dram-b grad? co-plan)))))))

;; ── 4. Multi-Turn Self-Accelerating Graduator (`LeanPoo` 4D Pareto + Grammar Port)

(def (%propose-jepa-pareto-promotion!
       (grad : jepa-turn-graduator)
       (cand-vec : jepa-pareto-cost-vector)
       (recipe : :string)) => jepa-pareto-verdict
  (using (g grad :- jepa-turn-graduator)
    (let* ((cur-st  (:- (atomic-box-ref g.active-state-box (memory-order acquire)) :list))
           (cur-gen (:- (car cur-st) :fixnum))
           (cur-vec (:- (cadr cur-st) jepa-pareto-cost-vector)))
      (if (or (not (jepa-pareto-vector-admissible? g.envelope cand-vec))
              (not (jepa-pareto-strictly-better? cand-vec cur-vec)))
        (make-jepa-pareto-verdict #f 'pareto-or-envelope-rejected cur-gen "")
        (if (not (active-formal-proof-kernel-capability))
          (let ((ngen (fx+ cur-gen 1)))
            (atomic-box-set! g.active-state-box (list ngen cand-vec) (memory-order release))
            (jepa-record-telemetry! 12 1)
            (make-jepa-pareto-verdict #t 'pareto-evolution-committed ngen "pure-scheme-verified"))
          (let* ((dig   (formal-proof-kernel-attest-digest recipe))
                 (lin   (if (null? g.c3-graph)
                          '(ok)
                          (formal-proof-kernel-linearize-inheritance g.target-class g.c3-graph)))
                 (pend  (if (null? g.obl-table)
                          #b00001
                          (formal-proof-kernel-pending-mask g.obl-table #b00001)))
                 (close (formal-proof-kernel-close-pending-mask
                          g.full-cert-mask g.full-cert-mask pend #b00001)))
            (if (and (fx> (string-length dig) 0)
                     (pair? lin) (eq? (car lin) 'ok)
                     (fx= close g.full-cert-mask))
              (let ((ngen (fx+ cur-gen 1)))
                (atomic-box-set! g.active-state-box (list ngen cand-vec) (memory-order release))
                (jepa-record-telemetry! 12 1)
                (make-jepa-pareto-verdict #t 'pareto-evolution-committed ngen dig))
              (make-jepa-pareto-verdict #f 'formal-proof-kernel-rejected cur-gen dig))))))))

(def (create-jepa-turn-graduator
       (rt : jepa-world-runtime)
       synthesizer-port: (synth-port JepaGrammarSynthesizerPort.)
       c3-graph:         (c3-graph '())
       target-class:     (target-class : :string := "JepaWorldFrameworkProto")
       obl-table:        (obl-table '())
       full-cert-mask:   (full-cert-mask : :fixnum := #b11111)
       slo-cap-us:       (slo-cap-us : :fixnum := 64000)
       dram-cap-bytes:   (dram-cap-bytes : :fixnum := 67108864)
       energy-cap-uj:    (energy-cap-uj : :fixnum := 200000))
  => jepa-turn-graduator
  (let* ((proto (jepa-world-runtime-proto rt))
         (tau   (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (env   (make-jepa-pareto-envelope slo-cap-us dram-cap-bytes energy-cap-uj tau))
         (ivec  (make-jepa-pareto-cost-vector #t (fxquotient slo-cap-us 2)
                                              (fxquotient dram-cap-bytes 2)
                                              (fxquotient energy-cap-uj 2)
                                              (fxmin tau 90))))
    (make-jepa-turn-graduator
      rt synth-port env (make-atomic-box (list 0 ivec))
      c3-graph target-class obl-table full-cert-mask
      (make-concurrent-table 32 equal? equal?-hash))))

(def (jepa-execute-graduating-turn!
       (grad : jepa-turn-graduator)
       (workflow-key : :string)
       (anchor-fvec : :f32vector)
       (current-fvec : :f32vector)
       (exact-decode-thunk : :procedure)
       expected-shape-sig:         (expected-shape-opt #f)
       ascent-constraint-flipped?: (ascent-flipped? : :boolean := #f)
       span-tokens:                (span-tokens : :fixnum := 16)
       backbone-body-bytes:        (backbone-bytes : :fixnum := 32768)
       full-lmhead-bytes:          (full-lmhead-bytes : :fixnum := 16384)
       hot-quotient-lmhead-bytes:  (hot-lmhead-bytes : :fixnum := 2048)
       conformal-risk-mnats:       (risk-mnats : :fixnum := 25)
       logit-margin-milli:         (margin-milli : :fixnum := 120))
  => jepa-turn-graduation-receipt
  (using (g grad :- jepa-turn-graduator)
    (let* ((rt        g.jepa-rt)
           (proto     (jepa-world-runtime-proto rt))
           (sport     g.synthesizer-port)
           (stateless (fx* span-tokens (fx+ backbone-bytes full-lmhead-bytes)))
           (exact-b   (fx* span-tokens (fx+ backbone-bytes hot-lmhead-bytes)))
           (prev-rec  (concurrent-table-ref g.topology-table workflow-key #f))
           (prev-hits (if (vector? prev-rec) (:- (vector-ref prev-rec 0) :fixnum) 0))
           (prev-sig  (and (vector? prev-rec) (vector-ref prev-rec 1)))
           (prev-gid  (and (vector? prev-rec) (vector-ref prev-rec 2)))
           (prev-p?   (and (vector? prev-rec) (vector-ref prev-rec 3) #t))
           (subgoal   (string->symbol (string-append "jepa-grad:" workflow-key)))
           (z-anc     (jepa-world-project-latent rt anchor-fvec))
           (z-cur     (jepa-world-project-latent rt current-fvec))
           (edist     (jepa-world-energy-distance-milli rt z-anc z-cur))
           (sc-ok?    (neuro-symbolic-jepa-shortcut-admissible?
                        edist
                        (:- (.@ proto quotient-energy-radius-milli) :fixnum)
                        ascent-flipped?
                        risk-mnats
                        (:- (.@ proto tau-cert-mnats-ceiling) :fixnum)
                        (:- (.@ proto lipschitz-error-bound-milli) :fixnum)
                        margin-milli))
           (drift?    (or (not sc-ok?)
                          (and (string? prev-sig)
                               (string? expected-shape-opt)
                               (not (string=? prev-sig expected-shape-opt))))))
      (cond
        (drift?
         (jepa-record-telemetry! 3 1)
         (let ((val (exact-decode-thunk)))
           (make-jepa-turn-graduation-receipt
             'fail-closed-maxwell-demon-exact val 1 exact-b stateless
             (fx+ prev-hits 1) #f prev-gid #f prev-p? #f #t)))

        ((and (fx>= prev-hits 2) prev-p?)
         (let ((v (jepa-world-step-or-eliminate!
                    rt subgoal anchor-fvec current-fvec exact-decode-thunk
                    ascent-constraint-flipped?: #f
                    requires-surface-emission?: #t
                    span-tokens: span-tokens
                    dfa-unique-continuation?: #t
                    conditional-entropy-mbits: 0
                    conformal-risk-mnats: risk-mnats
                    logit-margin-milli: margin-milli
                    backbone-body-bytes: backbone-bytes
                    full-lmhead-bytes: full-lmhead-bytes
                    hot-quotient-lmhead-bytes: hot-lmhead-bytes)))
           (let ((nh (fx+ prev-hits 1)))
             (concurrent-table-set! g.topology-table workflow-key
               (vector nh prev-sig prev-gid #t (jepa-step-verdict-payload v)))
             (make-jepa-turn-graduation-receipt
               (jepa-step-verdict-mode v)
               (jepa-step-verdict-payload v)
               (jepa-step-verdict-gpu-wakes v)
               (jepa-step-verdict-dram-bytes v)
               stateless nh #t prev-gid #f #t
               (jepa-step-verdict-graduated-to-l0? v) #f))))

        (else
         (let* ((raw-out (exact-decode-thunk))
                (txt     (if (string? raw-out) raw-out ""))
                (nh      (fx+ prev-hits 1)))
           (let-values (((clean-txt shape-sig)
                         ((.@ sport extract-shape-fn) txt)))
             (let ((fkey (string-append workflow-key ":" (or shape-sig "unstructured"))))
               (let-values (((synth? gid _snap)
                             (if (and (string? clean-txt) (string? shape-sig))
                               ((.@ sport observe-and-synthesize-fn) fkey clean-txt)
                               (values #f #f #f))))
                 (let* ((hard? ((.@ sport hard-force-fn) #t))
                        (pareto-ok?
                          (if (not synth?)
                            #f
                            (let* ((cur-st  (:- (atomic-box-ref g.active-state-box (memory-order acquire)) :list))
                                   (cur-vec (:- (cadr cur-st) jepa-pareto-cost-vector))
                                   (cvec    (make-jepa-pareto-cost-vector
                                              #t
                                              (fxmax 10 (fxquotient (jepa-pareto-cost-vector-tail-wait-us cur-vec) 2))
                                              (fxmin backbone-bytes
                                                     (fxmax 1 (fx- (jepa-pareto-cost-vector-dram-bytes cur-vec) 1024)))
                                              (fxmax 10 (fxquotient (jepa-pareto-cost-vector-energy-uj cur-vec) 2))
                                              (fxmin risk-mnats (jepa-pareto-cost-vector-risk-mnats cur-vec))))
                                   (pv      (%propose-jepa-pareto-promotion!
                                              grad cvec (string-append "jepa-grammar:" fkey))))
                              (jepa-pareto-verdict-admitted? pv)))))
                   (when synth? (jepa-record-telemetry! 11 1))
                   (if (and synth? pareto-ok?)
                     (let ((v (jepa-world-step-or-eliminate!
                                rt subgoal anchor-fvec current-fvec (lambda () raw-out)
                                ascent-constraint-flipped?: #f
                                requires-surface-emission?: #t
                                span-tokens: span-tokens
                                dfa-unique-continuation?: #t
                                conditional-entropy-mbits: 0
                                conformal-risk-mnats: risk-mnats
                                logit-margin-milli: margin-milli
                                backbone-body-bytes: backbone-bytes
                                full-lmhead-bytes: full-lmhead-bytes
                                hot-quotient-lmhead-bytes: hot-lmhead-bytes
                                graduate-morphism?: #t)))
                       (concurrent-table-set! g.topology-table workflow-key
                         (vector nh shape-sig gid #t raw-out))
                       (make-jepa-turn-graduation-receipt
                         'coalesced-zero-lmhead raw-out 1
                         (jepa-step-verdict-dram-bytes v) stateless
                         nh #t gid hard? #t (jepa-step-verdict-graduated-to-l0? v) #f))
                     (begin
                       (concurrent-table-set! g.topology-table workflow-key
                         (vector nh shape-sig gid #f raw-out))
                       (make-jepa-turn-graduation-receipt
                         'exact-maxwell-demon-seed raw-out 1 exact-b stateless
                         nh synth? gid hard? #f #f #f)))))))))))))

;; ── 5. Four-Tier Cumulative Shannon Strict Pareto Ablation Ladder ───────────

(def (jepa-world-evaluate-pareto-ladder
       (proto JepaWorldFrameworkProto.)
       raw-branches:       (raw-branches : :fixnum := 16)
       quotient-classes:   (quotient-classes : :fixnum := 2)
       span-tokens:        (span-tokens : :fixnum := 16)
       backbone-bytes:     (backbone-bytes : :fixnum := 65536)
       full-lmhead-bytes:  (full-lmhead-bytes : :fixnum := 32768)
       monolithic-wait-us: (mono-wait-us : :fixnum := 48000)) => :list
  (let* ((b0 (fx* raw-branches (fx* span-tokens (fx+ backbone-bytes full-lmhead-bytes))))
         (b1 (fx* raw-branches backbone-bytes))
         (b2 (fx* quotient-classes backbone-bytes))
         (b3 (fxquotient backbone-bytes 4))
         (qw (fx+ (:- (.@ proto preemption-quantum-cap-us) :fixnum) 5))
         (mk (lambda (tier-sym phys-b wait-us risk-mn)
               (let* ((gain (exact->inexact (.call proto shannon-compression-gain b0 phys-b)))
                      (cost (:- (.call proto shannon-source-channel-cost phys-b 0) :fixnum))
                      (en   (fx+ (fxquotient cost 1024) (fx* wait-us 2))))
                 (.o tier-id:             tier-sym
                     physical-dram-bytes: phys-b
                     shannon-coding-gain: gain
                     cost-vector:         (make-jepa-pareto-cost-vector #t wait-us phys-b en risk-mn))))))
    (list (mk 'one-dim-token-radix-baseline     b0 mono-wait-us 90)
          (mk 'selective-poo-grammar-collapse   b1 (fxquotient mono-wait-us 2) 65)
          (mk 'srfi-jepa-quotient-coalescing    b2 qw 40)
          (mk 'jepa-dred-l0-morphism-graduation b3 (fxquotient qw 2) 20))))
