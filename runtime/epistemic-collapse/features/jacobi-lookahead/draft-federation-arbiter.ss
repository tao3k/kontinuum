;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Context-Depth & Length/ROI-Dominant Draft-Federation Arbiter
;;; (`SuffixTreeDrafter` vs `W6->W4` `EpistemicTraceJit`)
;;; (`runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter.ss`).
;;;
;;; Matches `FourDimFederationAndComposedPvmClosure.lean` (`[RED-NEG 56..58]`) and
;;; `ContextDepthFederationAndMconeIsolation.lean` (Theorems 2..6 & `[RED-NEG 61..62]`):
;;;   - When `SuffixTreeDrafter` has no admitted match (`sx-len <= 1`), any valid
;;;     `TraceJit` cascade hit (`'hi6` or Maxwell-gated `'lo4`) wins.
;;;   - When `SuffixTreeDrafter` has an admitted match (`sx-len > 1`):
;;;       * Promoted `W_hi` (`'hi6`):
;;;           - Strictly dominates whenever `tj-window > sx-match-depth` (deeper
;;;             cross-session verified context evidence defeats shallow intra-turn
;;;             extrapolations like `" n "` — eliminating `[RED-NEG 61]`!).
;;;           - Otherwise (`sx-match-depth >= tj-window`), linear suffix requires
;;;             `tj-len > sx-len` and branched suffix requires `tj-len >= 2 * sx-len`.
;;;       * Maxwell-gated `W_lo` (`'lo4`):
;;;           - NEVER overrides a branched suffix tree (`[RED-NEG 62]`).
;;;           - Beats linear suffix iff `(tj-window > sx-match-depth ∧ tj-len >= sx-len)`
;;;             OR `tj-len >= 2 * sx-len` (`[RED-NEG 57]`).
;;;   - Hardware `linearWaveCap` is enforced fail-closed (`[RED-NEG 58]`) and every
;;;     winning chain is unconditionally verified on GPU (`0-ULP` exact).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `server/`,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/dispatch-guard
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        "suffix-tree-drafter.ss")

(export
  DraftFederationArbiter.
  QuotientDraftFederationArbiter.
  draft-federation-arbitrate          draft-federation-arbitrate$clos-generic
  draft-federation-arbitrate-guarded
  draft-federation-arbitrate-depth    draft-federation-arbitrate-depth$clos-generic
  draft-federation-arbitrate-depth-guarded
  draft-federation-select-wave!)

(.def (DraftFederationArbiter. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:        'decode-context-depth-draft-federation-arbiter
  implementation-name: 'suffix-tree-vs-w6-w4-trace-jit-context-depth-dominant-arbiter
  zero-ulp-exact?:     #t)

(.def (QuotientDraftFederationArbiter. self [DraftFederationArbiter.])
  feature-name:        'decode-quotient-aware-draft-federation-arbiter
  implementation-name: 'canonical-quotient-w6-w4-trace-jit-length-dominant-arbiter
  zero-ulp-exact?:     #t)

(.defgeneric draft-federation-arbitrate (arbiter sx-len sx-branches tj-len tj-tier))
(.defgeneric draft-federation-arbitrate-depth (arbiter sx-len sx-branches sx-match-depth tj-len tj-tier tj-window))

;; O(1) Maxwell observer direct path bit-for-bit identical to `arbitrateContextDepth`
;; (`ContextDepthFederationAndMconeIsolation.lean` & `BankedGdnPoolAndSafeQuotientSafety.lean`,
;; Theorem 52 & `[RED-NEG 50, 61, 62]`): ~2 ns per decode wave vs CLOS-MOP dynamic dispatch.
(def (%default-arbitrate-depth (sn : :fixnum) (sb : :fixnum) (sd : :fixnum)
                               (tn : :fixnum) (tj-tier : :symbol) (tw : :fixnum)) => :symbol
  (cond
    ((fx<= sn 1)
     (if (and (fx> tn 1) (not (eq? tj-tier 'miss))) 'trace-jit 'none))
    ((fx<= tn 1) 'suffix)
    ((eq? tj-tier 'scoped-w16) 'trace-jit)
    ((eq? tj-tier 'hi6)
     (cond
       ((fx> tw sd) 'trace-jit)
       ((fx= sb 0) (if (fx> tn sn) 'trace-jit 'suffix))
       (else (if (fx>= tn (fx* 2 sn)) 'trace-jit 'suffix))))
    ((eq? tj-tier 'lo4)
     (if (and (fx= sb 0)
              (or (and (fx> tw sd) (fx>= tn sn))
                  (fx>= tn (fx* 2 sn))))
       'trace-jit
       'suffix))
    ((eq? tj-tier 'cjk2)
     (if (and (fx= sb 0)
              (or (and (fx<= sd 2) (fx>= tn 4) (fx>= tn sn))
                  (fx>= tn (fx* 2 sn))))
       'trace-jit
       'suffix))
    (else 'suffix)))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype DraftFederationArbiter.)))
      (qualifier policy-append)
      '(context-depth-draft-federation length-roi-draft-federation hi6-anti-shadowing lo4-two-x-margin))

    (.defmethod (engine-capabilities (e (prototype QuotientDraftFederationArbiter.)))
      (qualifier policy-append)
      '(canonical-quotient-trace-jit-federation canonical-sub-alphabet-closure))

    ;; Exact 1-to-1 implementation of `arbitrateContextDepth` in
    ;; `ContextDepthFederationAndMconeIsolation.lean` (Theorems 2..6 & `[RED-NEG 61..62]`).
    (.defmethod (draft-federation-arbitrate-depth (a (prototype DraftFederationArbiter.))
                                                  sx-len sx-branches sx-match-depth
                                                  tj-len tj-tier tj-window)
      (%default-arbitrate-depth (:- sx-len :fixnum) (:- sx-branches :fixnum)
                                (:- sx-match-depth :fixnum) (:- tj-len :fixnum)
                                (:- tj-tier :symbol) (:- tj-window :fixnum)))

    ;; Backward-consistent 4-arg facade (`sx-match-depth = 6` -> pure length/ROI comparison).
    (.defmethod (draft-federation-arbitrate (a (prototype DraftFederationArbiter.))
                                            sx-len sx-branches tj-len tj-tier)
      (%default-arbitrate-depth
        (:- sx-len :fixnum) (:- sx-branches :fixnum) 6
        (:- tj-len :fixnum) (:- tj-tier :symbol)
        (cond ((eq? tj-tier 'hi6) 6) ((eq? tj-tier 'lo4) 4) (else 0))))))

;; O(1) `< 20 ns` revision-guarded inline-cache dispatch via `Std.Protocols.DispatchGuard`
;; preserving 100% live `.defmethod` / `:around` extensibility.
(def %draft-arbiter-guard
  (make-clos-revision-guard draft-federation-arbitrate$clos-generic))
(def %draft-arbiter-depth-guard
  (make-clos-revision-guard draft-federation-arbitrate-depth$clos-generic))

(def (draft-federation-arbitrate-depth-guarded arbiter (sn : :fixnum) (sb : :fixnum) (sd : :fixnum)
                                               (tn : :fixnum) (tj-tier : :symbol) (tw : :fixnum)) => :symbol
  (if (and (or (eq? arbiter DraftFederationArbiter.)
               (eq? arbiter QuotientDraftFederationArbiter.))
           (clos-dispatch-guard-coherent? %draft-arbiter-depth-guard))
    (%default-arbitrate-depth sn sb sd tn tj-tier tw)
    (:- (draft-federation-arbitrate-depth arbiter sn sb sd tn tj-tier tw) :symbol)))

(def (draft-federation-arbitrate-guarded arbiter (sn : :fixnum) (sb : :fixnum)
                                         (tn : :fixnum) (tj-tier : :symbol)) => :symbol
  (if (and (or (eq? arbiter DraftFederationArbiter.)
               (eq? arbiter QuotientDraftFederationArbiter.))
           (clos-dispatch-guard-coherent? %draft-arbiter-guard))
    (%default-arbitrate-depth
      sn sb 6 tn tj-tier
      (cond ((eq? tj-tier 'hi6) 6) ((eq? tj-tier 'lo4) 4) (else 0)))
    (:- (draft-federation-arbitrate arbiter sn sb tn tj-tier) :symbol)))

;; Arbitrate between an already-staged `SuffixTreeDrafter` proposal in
;; `v-toks-buf`/`v-pars-buf` and an optional `TraceJitWaveBridge.` cascade peek.
;; Returns `(values winner v-n br-cnt tj-hit?)` where `winner` is `'suffix`,
;; `'trace-jit`, or `'none`. When `'trace-jit` wins, `v-toks-buf`/`v-pars-buf`
;; are overwritten with the winning hardware-capped linear chain; when `'suffix`
;; wins, `v-toks-buf`/`v-pars-buf` are preserved (with GDN `br > 0` cap `<= 8`).
(def (draft-federation-select-wave! (arbiter : :t)
                                    (sx-drv : suffix-window-drafter)
                                    (ring : :s32vector)
                                    (tlen : :fixnum)
                                    (cur-tok : :fixnum)
                                    (sx-n-eff : :fixnum)
                                    (sx-br-eff : :fixnum)
                                    (wave-cap : :fixnum)
                                    (cold-cap : :fixnum)
                                    (hot? : :boolean)
                                    (turn-emitted : :fixnum)
                                    (trace-jit-opt : :t)
                                    (v-toks-buf : :s32vector)
                                    (v-pars-buf : :s32vector)
                                    (room : :fixnum)
                                    (has-rec? : :boolean)
                                    (has-moe? : :boolean)
                                    sx-ml-eff: (sx-ml-eff : :fixnum := 0))
  (let ((bcap (fxmin (s32vector-length v-toks-buf) (s32vector-length v-pars-buf))))
    (let-values (((tj-n draft tier max-len)
                  (if (trace-jit-wave-bridge? trace-jit-opt)
                    (trace-jit-bridge-peek-chain!
                      (:- trace-jit-opt trace-jit-wave-bridge)
                      cur-tok room has-rec? has-moe? hot? bcap)
                    (values 1 #f 'miss 0))))
      (let* ((tj-w   (if (trace-jit-wave-bridge? trace-jit-opt)
                       (trace-jit-bridge-tier-window
                         (:- trace-jit-opt trace-jit-wave-bridge) tier)
                       0))
             (winner (draft-federation-arbitrate-depth-guarded
                       arbiter sx-n-eff sx-br-eff sx-ml-eff tj-n tier tj-w)))
        (cond
          ((and (eq? winner 'trace-jit) (trace-jit-wave-bridge? trace-jit-opt))
           (let-values (((wn hit?)
                         (trace-jit-bridge-stage-proposal!
                           (:- trace-jit-opt trace-jit-wave-bridge)
                           cur-tok draft tier v-toks-buf v-pars-buf max-len)))
             (if hit?
               (values 'trace-jit wn 0 #t)
               (if (fx> sx-n-eff 1)
                 (values 'suffix sx-n-eff sx-br-eff #f)
                 (values 'none 1 0 #f)))))
          ((eq? winner 'suffix)
           (if (and has-rec? (fx> sx-br-eff 0) (fx> sx-n-eff 8))
             (let-values (((n8 b8 _m8)
                           (suffix-drafter-propose-from-root!
                             sx-drv ring tlen cur-tok 0
                             v-toks-buf v-pars-buf 1 (fxmin 8 wave-cap) 2 #t cold-cap hot?
                             turn-emitted)))
               (values 'suffix n8 b8 #f))
             (values 'suffix sx-n-eff sx-br-eff #f)))
          (else
           (values 'none 1 0 #f)))))))
