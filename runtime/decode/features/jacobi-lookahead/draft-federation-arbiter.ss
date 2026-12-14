;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Length/ROI-Dominant Draft-Federation Arbiter (`SuffixTreeDrafter` vs `W6->W4`
;;; `EpistemicTraceJit`) (`runtime/decode/features/jacobi-lookahead/draft-federation-arbiter.ss`).
;;;
;;; Matches `dev/proofs/lean/persistent-cps-mimo/FourDimFederationAndComposedPvmClosure.lean`
;;; (Theorems 1..6 & `[RED-NEG 56..58]`):
;;;   - When `SuffixTreeDrafter` has no admitted match (`sx-len <= 1`), any valid
;;;     `TraceJit` cascade hit (`'hi6` or Maxwell-gated `'lo4`) wins.
;;;   - When `SuffixTreeDrafter` has an admitted match (`sx-len > 1`):
;;;       * Promoted `W6` (`'hi6`) beats a linear suffix chain (`sx-branches = 0`)
;;;         iff `tj-len > sx-len`, and beats a branched suffix tree (`sx-branches > 0`)
;;;         iff `tj-len >= 2 * sx-len` — eliminating `[RED-NEG 56]` short-repeat shadowing!
;;;       * Maxwell-gated `W4` (`'lo4`) NEVER overrides a branched suffix tree, and
;;;         beats a linear suffix chain ONLY when `tj-len >= 2 * sx-len` (`[RED-NEG 57]`).
;;;   - Hardware `linearWaveCap` is enforced fail-closed (`[RED-NEG 58]`) and every
;;;     winning chain is unconditionally verified on GPU (`0-ULP` exact).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `server/`,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/decode/trace-jit-wave-bridge
        "suffix-tree-drafter.ss")

(export
  DraftFederationArbiter.
  draft-federation-arbitrate          draft-federation-arbitrate$clos-generic
  draft-federation-select-wave!)

(.def (DraftFederationArbiter. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:        'decode-length-roi-draft-federation-arbiter
  implementation-name: 'suffix-tree-vs-w6-w4-trace-jit-length-dominant-arbiter
  zero-ulp-exact?:     #t)

(.defgeneric draft-federation-arbitrate (arbiter sx-len sx-branches tj-len tj-tier))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype DraftFederationArbiter.)))
      (qualifier policy-append)
      '(length-roi-draft-federation hi6-anti-shadowing lo4-two-x-margin))

    ;; Exact 1-to-1 implementation of `arbitrateDraftFederation` in
    ;; `FourDimFederationAndComposedPvmClosure.lean`.
    (.defmethod (draft-federation-arbitrate (a (prototype DraftFederationArbiter.))
                                            sx-len sx-branches tj-len tj-tier)
      (let ((sn (:- sx-len :fixnum))
            (sb (:- sx-branches :fixnum))
            (tn (:- tj-len :fixnum)))
        (if (fx<= sn 1)
          (if (and (fx> tn 1) (not (eq? tj-tier 'miss)))
            'trace-jit
            'none)
          (cond
            ((eq? tj-tier 'hi6)
             (if (fx= sb 0)
               (if (fx> tn sn) 'trace-jit 'suffix)
               (if (fx>= tn (fx* 2 sn)) 'trace-jit 'suffix)))
            ((eq? tj-tier 'lo4)
             (if (and (fx= sb 0) (fx>= tn (fx* 2 sn)))
               'trace-jit
               'suffix))
            (else 'suffix)))))))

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
                                    (has-moe? : :boolean))
  (let ((bcap (fxmin (s32vector-length v-toks-buf) (s32vector-length v-pars-buf))))
    (let-values (((tj-n draft tier max-len)
                  (if (trace-jit-wave-bridge? trace-jit-opt)
                    (trace-jit-bridge-peek-chain!
                      (:- trace-jit-opt trace-jit-wave-bridge)
                      cur-tok room has-rec? has-moe? hot? bcap)
                    (values 1 #f 'miss 0))))
      (let ((winner (draft-federation-arbitrate arbiter sx-n-eff sx-br-eff tj-n tier)))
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
