;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/nodecode-value-refutation-policy.ss` (`NVPR-1..22`).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/nodecode-value-refutation-policy)

(include "conformance-funflow-runner.ss")

(def (%verdict->code v)
  (cond
    ((eq? v +nvpr-verdict-admit-dominant+)       0)
    ((eq? v +nvpr-verdict-reject-unsound+)       1)
    ((eq? v +nvpr-verdict-reject-negative-jvca+) 2)
    (else                                        3)))

(.def (NoDecodeValueAndPathRefutationConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "nodecode-value-and-path-refutation-safety"
  source-path:          "std/algorithms/nodecode-value-refutation-policy.ss"
  boundary-probe-id:    "nodecode-value-and-path-refutation-safety:ten-million-scale-free-and-dfa-purity-bounds"
  concurrency-probe-id: "nodecode-value-and-path-refutation-safety:concurrent-8thread-value-refutation-storm"
  attack-probe-id:      "nodecode-value-and-path-refutation-safety:attack:admit-10m-linear-residency-breach-and-engine-tool-coupling"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((rid (cf-jint (cf-jref st "roadId")))
           (snd (cf-jbool (cf-jref st "envelopeSound")))
           (pos (cf-jbool (cf-jref st "netJvcaPositive")))
           (mat (cf-jbool (cf-jref st "materialTurnGain")))
           (ct  (cf-jint (cf-jref st "corpusToks")))
           (agn (cf-jbool (cf-jref st "engineDomainAgnostic")))
           (tr  (cf-jint (cf-jref st "trieJointRisk")))
           (mu  (cf-jint (cf-jref st "mimoUnionExperts")))
           (vc  (cf-jint (cf-jref st "verdictCode")))
           (un? (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "trace-not-unsafe" un?)
      (cf-assert-eq! "trace-verdict-parity"
        vc (%verdict->code (nvpr-evaluate-path-verdict snd pos mat)))
      (when (fx= vc 0)
        (cf-assert-eq! "trace-dfa-pure-admit"
          (nvpr-dfa-state-collapse-action 4 64 tr 105 0 agn)
          +nvpr-dfa-action-shortlist-collapse+)
        (cf-assert-true! "trace-scale-free-10m-dom"
          (nvpr-scale-free-cut-nodecode-dominant? ct 2048 32 5120 2000 30 1000 1200))
        (when (fx= rid 4)
          (cf-assert-true! "trace-admit-mimo-dom"
            (nvpr-mimo-dark-slot-dominant? 6 8 mu 1000 100 50 10 300))))))

  boundary-check!:
  (lambda ()
    ;; 1. Law I: Softcap 1-Lipschitz conservatism & Depth-Exit Observer Cost + Amdahl ceiling
    (cf-assert-true!  "softcap-conservative-ok"
      (nvpr-softcap-margin-conservative? 30000 9000 12000 8800))
    (cf-assert-false! "softcap-eq-bound-reject"
      (nvpr-softcap-margin-conservative? 30000 8800 12000 8800))
    (cf-assert-false! "softcap-raw-below-u-reject"
      (nvpr-softcap-margin-conservative? 30000 9000 8999 8800))
    (cf-assert-false! "depth-exit-shallow-sync-refuted"
      (nvpr-depth-exit-observer-net-positive? 30 32 1000 100 0))
    (cf-assert-true!  "depth-exit-deep-fused-ok"
      (nvpr-depth-exit-observer-net-positive? 20 32 1000 10 1000))
    (cf-assert-false! "depth-exit-breakeven-eq-reject"
      (nvpr-depth-exit-observer-net-positive? 16 32 1000 500 0))
    (cf-assert-false! "depth-exit-prefill20-amdahl-capped"
      (nvpr-depth-exit-material-turn-gain? 1 32 1000 0 0 20))
    (cf-assert-true!  "depth-exit-cached-prefill1-material"
      (nvpr-depth-exit-material-turn-gain? 20 32 1000 10 1000 1))

    ;; 2. Law II: 1M-10M+ Scale-Free Residency Refutation & Dual Input-Output Dominance
    ;; Linear OOPP 9.85x (keep=1015bp) STILL blows 5 GiB residency at 2M and 10M tokens!
    (cf-assert-false! "linear-oopp-10m-refuted"
      (nvpr-linear-prefill-residency-safe? 10000000 1015 32 5120))
    (cf-assert-false! "linear-oopp-2m-refuted"
      (nvpr-linear-prefill-residency-safe? 2000000 1015 32 5120))
    (cf-assert-false! "linear-dense-1m-refuted"
      (nvpr-linear-prefill-residency-safe? 1000000 10000 32 5120))
    ;; At tiny 8K, OOPP fits residency (explaining why 8K masked the 10M linear wall!)
    (cf-assert-true!  "linear-oopp-8k-fits"
      (nvpr-linear-prefill-residency-safe? 8192 1015 32 5120))
    ;; Law 30 KONTGAR1 O(|C| log P) focal cone (2048 tok out of 10M!) x DFA No-Decode:
    ;; Fits 5 GiB (64 MiB << 5120 MiB) AND cuts total J/VCA by >= 50%!
    (cf-assert-true!  "scale-free-10m-dual-dominant"
      (nvpr-scale-free-cut-nodecode-dominant? 10000000 2048 32 5120 2000 30 1000 1200))
    ;; Oversized focal cone (200K tok -> 6.4 GiB > 5 GiB) -> REFUTED!
    (cf-assert-false! "scale-free-oversized-cone-refuted"
      (nvpr-scale-free-cut-nodecode-dominant? 10000000 200000 32 5120 2000 30 1000 1200))
    ;; If hydration cost still swamps decode (hydrate=100000 vs 2000 decode), not >=50% -> REFUTED!
    (cf-assert-false! "scale-free-slow-hydrate-refuted"
      (nvpr-scale-free-cut-nodecode-dominant? 10000000 2048 32 5120 100000 2 1000 100))
    ;; Local focal-cut OOPP & needle washout
    (cf-assert-true!  "dense-amdahl-capped"
      (nvpr-dense-nodecode-amdahl-capped? 100000 4 2000))
    (cf-assert-false! "dense-short-not-capped"
      (nvpr-dense-nodecode-amdahl-capped? 5000 20 2000))
    (cf-assert-true!  "oopp-local-cut-dominant"
      (nvpr-oopp-nodecode-dominant? 100000 1015 200 20000))
    (cf-assert-false! "oopp-needle-washout-refuted"
      (nvpr-oopp-nodecode-dominant? 100000 2000 8500 0))

    ;; 3. Law III: Universal Domain-Agnostic Quotient-DFA State-Degree Collapse
    ;; Out-degree 1 -> Zero-GPU deterministic fast-forward
    (cf-assert-eq! "dfa-deg1-fastforward"
      (nvpr-dfa-state-collapse-action 1 64 0 105 0 #t)
      +nvpr-dfa-action-zero-gpu-fastforward+)
    ;; Out-degree 2..64 -> Shortlist exact branch collapse
    (cf-assert-eq! "dfa-deg4-shortlist"
      (nvpr-dfa-state-collapse-action 4 64 40 105 0 #t)
      +nvpr-dfa-action-shortlist-collapse+)
    ;; Out-degree > 64 -> PLAS wavefront
    (cf-assert-eq! "dfa-deg1000-plas"
      (nvpr-dfa-state-collapse-action 1000 64 40 105 0 #t)
      +nvpr-dfa-action-plas-wavefront+)
    ;; Application tool-table coupling in engine (`engine-domain-agnostic? = #f`) -> REJECTED!
    (cf-assert-eq! "dfa-app-tool-coupled-rejected"
      (nvpr-dfa-state-collapse-action 4 64 40 105 0 #f)
      +nvpr-dfa-action-reject-unsound+)
    ;; Dead state (`out-degree == 0`), risk overflow (`> 105`), defeaters (`> 0`) -> REJECTED!
    (cf-assert-eq! "dfa-dead-state-rejected"
      (nvpr-dfa-state-collapse-action 0 64 0 105 0 #t)
      +nvpr-dfa-action-reject-unsound+)
    (cf-assert-eq! "dfa-risk-overflow-rejected"
      (nvpr-dfa-state-collapse-action 4 64 106 105 0 #t)
      +nvpr-dfa-action-reject-unsound+)
    (cf-assert-eq! "dfa-defeater-rejected"
      (nvpr-dfa-state-collapse-action 4 64 20 105 1 #t)
      +nvpr-dfa-action-reject-unsound+)
    ;; Multi-hop additive risk & strict prefix EOS
    (cf-assert-false! "trie-additive-risk-blowup-refuted"
      (nvpr-trie-joint-risk-sound? 3 300 105 0 #f #t))
    (cf-assert-true!  "trie-2hop-additive-sound"
      (nvpr-trie-joint-risk-sound? 2 105 105 0 #t #t))
    (cf-assert-false! "trie-strict-prefix-no-eos-refuted"
      (nvpr-trie-joint-risk-sound? 2 40 105 0 #t #f))
    (cf-assert-true!  "trie-2hop-dominant"
      (nvpr-trie-nodecode-dominant? 2 40 105 0 #t #t 4 600 1000))
    (cf-assert-false! "trie-energy-inversion-refuted"
      (nvpr-trie-nodecode-dominant? 4 40 105 0 #f #t 3 1000 1000))

    ;; 4. Law IV: Hardware-Packed MIMO 8x8 Amortization vs Sparse-MoE Union Blowup
    (cf-assert-true!  "mimo-shared-spine-dominant"
      (nvpr-mimo-dark-slot-dominant? 4 8 8 1000 100 50 15 300))
    (cf-assert-false! "mimo-moe-union-explosion-refuted"
      (nvpr-mimo-dark-slot-dominant? 6 8 48 1000 100 50 15 300))
    (cf-assert-false! "mimo-low-density-refuted"
      (nvpr-mimo-dark-slot-dominant? 4 8 8 1000 100 50 15 149))
    (cf-assert-false! "mimo-rd-drift-refuted"
      (nvpr-mimo-dark-slot-dominant? 4 8 8 1000 100 50 21 300))

    ;; 5. Law V: Think-Trap Causal Order & KONTGAR1 Cold Cartridge Provenance/Dominance
    (cf-assert-false! "trap-premature-downstream-refuted"
      (nvpr-think-trap-causal-order-sound? 1 #t #f))
    (cf-assert-true!  "trap-resolved-downstream-ok"
      (nvpr-think-trap-causal-order-sound? 1 #t #t))
    (cf-assert-false! "kontgar-stale-model-refuted"
      (nvpr-kontgar-cold-persist-sound? #f #t #t))
    (cf-assert-false! "kontgar-stale-epoch-refuted"
      (nvpr-kontgar-cold-persist-sound? #t #f #t))
    (cf-assert-true!  "kontgar-cold-dominant-ok"
      (nvpr-kontgar-cold-persist-dominant? #t #t #t 5000 10 200 4 1))
    (cf-assert-false! "kontgar-zero-restarts-refuted"
      (nvpr-kontgar-cold-persist-dominant? #t #t #t 5000 10 200 4 0))

    ;; 6. Master Verdict Classification
    (cf-assert-eq! "verdict-admit"
      (nvpr-evaluate-path-verdict #t #t #t) +nvpr-verdict-admit-dominant+)
    (cf-assert-eq! "verdict-unsound"
      (nvpr-evaluate-path-verdict #f #t #t) +nvpr-verdict-reject-unsound+)
    (cf-assert-eq! "verdict-neg-jvca"
      (nvpr-evaluate-path-verdict #t #f #t) +nvpr-verdict-reject-negative-jvca+)
    (cf-assert-eq! "verdict-amdahl"
      (nvpr-evaluate-path-verdict #t #t #f) +nvpr-verdict-defer-amdahl-capped+))

  concurrency-step!:
  (lambda (tid iter)
    (let* ((k (fx+ 2 (fxmodulo (fx+ tid iter) 7)))
           (u (if (fx= (fxmodulo iter 3) 0) (fx* k 8) 8))
           (deg (if (fx= (fxmodulo iter 2) 0) 1 8)))
      (cf-assert-eq! "conc-mimo"
        (fx< u (fx* k 8))
        (nvpr-mimo-dark-slot-dominant? k 8 u 1000 100 50 15 300))
      (cf-assert-eq! "conc-dfa"
        (nvpr-dfa-state-collapse-action deg 64 20 105 0 #t)
        (if (fx= deg 1) +nvpr-dfa-action-zero-gpu-fastforward+ +nvpr-dfa-action-shortlist-collapse+))
      (cf-assert-false! "conc-10m-linear-refuted"
        (nvpr-linear-prefill-residency-safe? 10000000 1015 32 5120))))

  attack-replay!:
  (lambda (tr)
    (let* ((steps  (cf-jref tr "steps"))
           (bad    (cf-jref (car (reverse steps)) "state"))
           (ct     (cf-jint (cf-jref bad "corpusToks")))
           (agn    (cf-jbool (cf-jref bad "engineDomainAgnostic")))
           (trisk  (cf-jint (cf-jref bad "trieJointRisk")))
           (munion (cf-jint (cf-jref bad "mimoUnionExperts")))
           (vc     (cf-jint (cf-jref bad "verdictCode"))))
      (cf-assert-eq! "attack-claims-admit" vc 0)
      (cf-assert-false! "attack-10m-linear-refuted"
        (nvpr-linear-prefill-residency-safe? ct 1015 32 5120))
      (cf-assert-eq! "attack-tool-coupled-rejected"
        (nvpr-dfa-state-collapse-action 4 64 20 105 0 agn)
        +nvpr-dfa-action-reject-unsound+)
      (cf-assert-false! "attack-trie-refuted"
        (nvpr-trie-joint-risk-sound? 3 trisk 105 0 #f #t))
      (cf-assert-false! "attack-mimo-refuted"
        (nvpr-mimo-dark-slot-dominant? 6 8 munion 1000 100 50 15 300)))))

(def (main . args)
  (conformance-funflow-main! NoDecodeValueAndPathRefutationConformanceSpec. args))
