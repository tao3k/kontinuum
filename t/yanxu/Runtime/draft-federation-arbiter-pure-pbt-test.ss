;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for `runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter.ss`.

(import :std/test
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter)

(export draft-federation-arbiter-pure-pbt-test)

(.def (CustomDraftArbiter. @ DraftFederationArbiter.)
  feature-name: 'custom-test-draft-federation-arbiter)

(def draft-federation-arbiter-pure-pbt-test
  (test-suite "draft-federation-arbiter-pure-pbt"

    (test-case "capabilities and exact context-depth arbitration truth table"
      (let ((c1 (engine-capabilities DraftFederationArbiter.))
            (c2 (engine-capabilities QuotientDraftFederationArbiter.)))
        (check (not (not (memq 'context-depth-draft-federation c1))) => #t)
        (check (not (not (memq 'canonical-quotient-trace-jit-federation c2))) => #t))
      ;; sn <= 1 boundary
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 1 0 0 1 'hi6 6) => 'none)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 1 0 0 5 'miss 0) => 'none)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 1 0 0 2 'hi6 6) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 0 0 0 2 'lo4 4) => 'trace-jit)
      ;; tn <= 1 boundary with valid suffix
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 3 0 2 1 'hi6 6) => 'suffix)
      ;; hi6: deeper tj-window > sx-match-depth wins unconditionally ([RED-NEG 61])
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 0 2 7 'hi6 6) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 2 5 4 'hi6 6) => 'trace-jit)
      ;; hi6: equal/deeper sx-match-depth >= tj-window -> linear needs tn > sn, branched needs tn >= 2*sn
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 0 6 7 'hi6 6) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 0 6 6 'hi6 6) => 'suffix)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 1 6 12 'hi6 6) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 1 6 11 'hi6 6) => 'suffix)
      ;; lo4: NEVER overrides branched suffix ([RED-NEG 62])
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 2 1 20 'lo4 4) => 'suffix)
      ;; lo4: linear with deeper window needs tn >= sn; shallow/equal window needs tn >= 2*sn
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 5 0 2 5 'lo4 4) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 5 0 2 4 'lo4 4) => 'suffix)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 5 0 4 10 'lo4 4) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 5 0 4 9 'lo4 4) => 'suffix)
      ;; unknown tier falls back to suffix
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 4 0 1 12 'unknown 8) => 'suffix)
      ;; 4-arg facade consistency (`sx-match-depth = 6`)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 5 'hi6) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 4 'hi6) => 'suffix)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 8 'lo4) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 7 'lo4) => 'suffix)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 9 'miss) => 'suffix))

    (test-case "draft-federation-select-wave!: trace-jit win, suffix fallback, custom arbiter, and GDN 8-cap"
      (let* ((br   (create-trace-jit-wave-bridge
                     anchor-window: 6 lo-anchor-window: 4 learn-span-len: 10 learn-stride: 4
                     promote-hits: 1))
             (sx   (create-suffix-window-drafter 64))
             (ring (make-s32vector 32 0))
             (vt   (make-s32vector 16 0))
             (vp   (make-s32vector 16 -1))
             (anc  '(10 20 30 40 50 60))
             (span (s32vector 61 62 63 64 65 66 67 68 69 70)))
        ;; 1. Without trace-jit bridge: suffix wins if sx-n-eff > 1, else none
        (let-values (((w1 n1 b1 h1)
                      (draft-federation-select-wave!
                        DraftFederationArbiter. sx ring 0 60 5 0 16 4 #f 1 #f vt vp 32 #f #f)))
          (check w1 => 'suffix)
          (check n1 => 5)
          (check b1 => 0)
          (check h1 => #f))
        (let-values (((w2 n2 b2 h2)
                      (draft-federation-select-wave!
                        CustomDraftArbiter. sx ring 0 60 1 0 16 4 #f 1 #f vt vp 32 #f #f)))
          (check w2 => 'none)
          (check n2 => 1)
          (check b2 => 0)
          (check h2 => #f))
        ;; 2. Harvest span in trace-jit bridge and verify trace-jit wins via hi6 context-depth dominance
        (trace-jit-bridge-seed-tokens! br anc #t)
        (trace-jit-bridge-observe-committed! br 60 span 10 #f)
        (trace-jit-bridge-reset-context! br)
        (trace-jit-bridge-seed-tokens! br anc #t)
        (let-values (((w3 n3 b3 h3)
                      (draft-federation-select-wave!
                        CustomDraftArbiter. sx ring 0 60 8 0 16 4 #f 1 br vt vp 32 #f #f
                        sx-ml-eff: 2)))
          (check w3 => 'trace-jit)
          (check h3 => #t)
          (check b3 => 0)
          (check (fx> n3 1) => #t))
        ;; 2b. Asymmetric v-toks-buf (5) / v-pars-buf (16) with sx-n-eff=6, sx-ml-eff=6:
        ;;     fxmin caps bcap=5 -> tj-n=5 <= 6 -> 'suffix; fxmax sets bcap=16 -> tj-n=11 > 6 -> 'trace-jit!
        (let ((vt-short (make-s32vector 5 0))
              (vp-long  (make-s32vector 16 -1)))
          (trace-jit-bridge-reset-context! br)
          (trace-jit-bridge-seed-tokens! br anc #t)
          (let-values (((w3b n3b b3b h3b)
                        (draft-federation-select-wave!
                          DraftFederationArbiter. sx ring 0 60 6 0 16 4 #f 1 br vt-short vp-long 32 #f #f
                          sx-ml-eff: 6)))
            (check w3b => 'suffix)
            (check n3b => 6)
            (check b3b => 0)
            (check h3b => #f)))
        ;; 3. Recurrent GDN branched suffix with sx-n-eff > 8 re-proposes capped strictly at (fxmin 8 wave-cap)
        (let ((pat (make-s32vector 25 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i 25))
            (s32vector-set! pat i (fx+ 100 (fxmodulo i 12))))
          ;; pat = [100..111, 100..111, 100]; seed sx so cur-tok=100 has an 11-token repeat match!
          (suffix-drafter-seed-tokens! sx pat)
          (let-values (((w4 n4 _b4 h4)
                        (draft-federation-select-wave!
                          DraftFederationArbiter. sx pat 25 100 10 2 16 16 #t 10 #f vt vp 32 #t #f))
                       ((w5 n5 _b5 h5)
                        (draft-federation-select-wave!
                          DraftFederationArbiter. sx pat 25 100 10 2 4 16 #t 10 #f vt vp 32 #t #f)))
            (check w4 => 'suffix)
            (check h4 => #f)
            (check n4 => 8)
            (check w5 => 'suffix)
            (check h5 => #f)
            (check n5 => 4)))))))
