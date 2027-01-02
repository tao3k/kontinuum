;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Yuanxu PBT for Dual-Epoch Federated `Bucket-1` -> `(http-plane +l0-morphism-gateway)`
;;; Promotion, Cross-Vocabulary Multi-Token Re-Anchoring (`248,320 != 262,144`),
;;; Zero-GPU OpenAI Resolution, and Immediate `DRed` / `SI-Plasticity` Retraction.

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export federated-l0-http-promotion-pbt-test)

(def (%make-cross-vocab-cartridge
       prompt lemma
       claimed-risk: (risk 12)
       epoch-gen:    (ep 1)
       tier0-proof:  (pbytes #f)
       vocab-digest: (vdig 248320))
  (efed.make-epistemic-bucket1-cartridge
    'universal
    'canonical-utf8-ast-proof
    #x1122334455667788
    #xAABBCCDD
    vdig
    ep
    risk
    (if (u8vector? pbytes) #t #f)
    0
    1
    prompt
    lemma
    (if (u8vector? pbytes) pbytes (make-u8vector 0 0))))

(def federated-l0-http-promotion-pbt-test
  (test-suite "Federated Bucket-1 -> HttpPlane +l0-morphism-gateway Dual-Epoch Promotion PBT"

    (test-case "FL0-1: Verified cross-vocab (248K -> 262K) multi-token lemma promotes into 0-GPU L0 TLB"
      (let* ((gw     (l0gw.create-l0-morphism-gateway))
             (peer   (efed.epistemic-federation-peer-create
                       "did:kont:gemma4-26b-rx"
                       vocab-digest: 262144
                       weight-merkle: #x9988776655443322
                       layout-digest: #x11223344
                       eps-hw-milli: 15))
             (prompt "What is the exact product of 17 and 23?")
             (lemma  "391")
             (req    (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                           ("temperature" 0.0) ("n" 1))))
        (unwind-protect
          (begin
            ;; Before federation harvest: non-distiller prompt misses L0 TLB
            (let-values (((h0? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve! gw req allow-fresh-distill?: #f)))
              (check h0? => #f))
            ;; Sender (vocab=248320) publishes Universal canonical UTF-8 cartridge over Bucket-1 ring
            (check (efed.epistemic-federation-send-bucket1-cartridge!
                     peer (%make-cross-vocab-cartridge prompt lemma epoch-gen: 1))
                   => #t)
            ;; Receiver (vocab=262144) verifies 3 re-tokenized digits via XVF-2 sequence verifier
            (l0gw.l0-morphism-gateway-attach-federation-peer!
              gw peer
              (lambda (_p l)
                (if (string=? l "391")
                  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(1003 1009 1001)
                    (lambda (_i _t) (values #t 1400 1))
                    eps-hw-milli: 15)
                  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(9999)
                    (lambda (_i _t) (values #t -5000 1))
                    eps-hw-milli: 15))))
            ;; Live OpenAI resolution auto-harvests, promotes, and hits at 0 GPU dispatches!
            (let-values (((h1? ans1 mk1 c1? _ns1)
                          (l0gw.l0-morphism-gateway-try-resolve! gw req allow-fresh-distill?: #f)))
              (check h1? => #t)
              (check ans1 => "391")
              (check mk1 => 'bucket1-federated-tier1)
              (check c1? => #t))
            (let ((st (l0gw.l0-morphism-gateway-stats gw)))
              (check (cdr (assq 'federated-promoted st)) => 1)
              (check (cdr (assq 'federated-hits st)) => 1)
              (check (cdr (assq 'gpu-wave-dispatches st)) => 0))
            ;; DRed retraction (`fact_updates`) IMMEDIATELY fences and evicts promoted lemma!
            (check (l0gw.l0-morphism-gateway-retract-dred-epoch! gw) => 2)
            (let-values (((h2? _a2 _m2 _c2 _n2)
                          (l0gw.l0-morphism-gateway-try-resolve! gw req allow-fresh-distill?: #f)))
              (check h2? => #f))
            (check (cdr (assq 'epoch-fenced (l0gw.l0-morphism-gateway-stats gw))) => 1))
          (efed.epistemic-federation-peer-close! peer))))

    (test-case "FL0-2: Spoofed low-risk hallucinations, tie-band, and stale-epoch cartridges NEVER promote"
      (let* ((gw   (l0gw.create-l0-morphism-gateway))
             (peer (efed.epistemic-federation-peer-create
                     "did:kont:gemma4-26b-guard"
                     vocab-digest: 262144
                     eps-hw-milli: 15)))
        (unwind-protect
          (begin
            ;; Advance gateway DRed epoch to 5 before harvest
            (do ((i 0 (fx+ i 1))) ((fx>= i 4))
              (l0gw.l0-morphism-gateway-retract-dred-epoch! gw))
            (check (l0gw.l0-morphism-gateway-dred-epoch gw) => 5)
            ;; 1) Spoofed low-risk multi-token hallucination (trailing token -7500)
            (check (efed.epistemic-federation-send-bucket1-cartridge!
                     peer (%make-cross-vocab-cartridge "P-spoof" "999" epoch-gen: 5))
                   => #t)
            ;; 2) Honest tie-band lemma (margin -12 in [-30, +30]) -> tie-reanchor, NOT promoted!
            (check (efed.epistemic-federation-send-bucket1-cartridge!
                     peer (%make-cross-vocab-cartridge "P-tie" "42" epoch-gen: 5))
                   => #t)
            ;; 3) Stale DRed epoch (epoch-gen = 4 < live 5) even with Tier-0 Ascent proof -> REJECTED!
            (let ((pbytes (efed.build-ascent-tier0-proof-bytes "P-stale" "120" #x1234 "ascent-rule")))
              (check (efed.epistemic-federation-send-bucket1-cartridge!
                       peer (%make-cross-vocab-cartridge "P-stale" "120" epoch-gen: 4 tier0-proof: pbytes))
                     => #t))
            ;; 4) Fresh Tier-0 Ascent proof at epoch-gen = 5 -> PROMOTED!
            (let ((pbytes (efed.build-ascent-tier0-proof-bytes "P-fresh" "120" #x1234 "ascent-rule")))
              (check (efed.epistemic-federation-send-bucket1-cartridge!
                       peer (%make-cross-vocab-cartridge "P-fresh" "120" epoch-gen: 5 tier0-proof: pbytes))
                     => #t))
            (let-values (((prom rej _vs)
                          (l0gw.l0-morphism-gateway-harvest-federation-peer!
                            gw peer
                            (lambda (p _l)
                              (cond
                                ((string=? p "P-spoof")
                                 (qsm.gpu-prog-verify-cross-vocab-sequence!
                                   '(1 2 3)
                                   (lambda (i _t) (values #t (if (fx= i 2) -7500 3000) 1))
                                   eps-hw-milli: 15))
                                ((string=? p "P-tie")
                                 (qsm.gpu-prog-verify-cross-vocab-sequence!
                                   '(1 2)
                                   (lambda (i _t) (values #t (if (fx= i 1) -12 2000) 1))
                                   eps-hw-milli: 15))
                                (else -9000))))))
              (check prom => 1)
              (check rej => 3))
            ;; Only "P-fresh" hits the zero-GPU TLB!
            (let-values (((h-sp? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw (hash ("prompt" "P-spoof")) allow-fresh-distill?: #f)))
              (check h-sp? => #f))
            (let-values (((h-ti? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw (hash ("prompt" "P-tie")) allow-fresh-distill?: #f)))
              (check h-ti? => #f))
            (let-values (((h-st? _a _m _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw (hash ("prompt" "P-stale")) allow-fresh-distill?: #f)))
              (check h-st? => #f))
            (let-values (((h-ok? ans mk _c _n)
                          (l0gw.l0-morphism-gateway-try-resolve!
                            gw (hash ("prompt" "P-fresh")) allow-fresh-distill?: #f)))
              (check h-ok? => #t)
              (check ans => "120")
              (check mk => 'bucket1-federated-tier0)))
          (efed.epistemic-federation-peer-close! peer))))))
