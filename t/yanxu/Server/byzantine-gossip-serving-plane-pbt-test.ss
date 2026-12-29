;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/byzantine-gossip-serving-plane-pbt-test
;;; Feature:   Red-Blue PBT for Law #6 Zero-Authority Super-Byzantine Capsule
;;;            Gossip Serving Plane (`48.01` + `01.04`) and Live OpenAI
;;;            `"thinking_grammar": "thought-graph-ast"` Zero-GPU Rescue:
;;;              1. Super-Byzantine Sybil immunity (`99999` peer votes strictly ignored)
;;;              2. Cross-silicon Tier-C `2 * eps_hw` reconciliation (`0%` honest false slash)
;;;              3. Gossip-to-OpenAI warm Tier-L0 short-circuit & 0-GPU pressure rescue
;;;              4. Anti-DoS `<= 500 us/frame` E-core clamp preserving `120 Hz` VSync headroom
;;;              5. Capability confinement & coupled bi-temporal epoch+cone revocation
;;;              6. Leaderless CRDT bitset sync, Prometheus exposition & zero-mutex hygiene

(import :std/test
        :std/misc/ports
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router)

(export byzantine-gossip-serving-plane-pbt-test)

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx= nn 0)
      #t
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (cond
               ((fx>= j nn) #t)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (chk (fx+ j 1)))
               (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%fixture-spec-clear)
  (make-ascent-think-spec
    '() '((within certified_bound)) '((nonzero zero))
    '((denom nonzero true) (bound certified_bound 152KiB))))

(def (%fixture-spec-tie)
  (make-ascent-think-spec
    '() '((ready verified_ready)) '((nonzero zero))
    '((gate verified_ready ok))))

(def %fixture-doc-clear
  (string-append
    "thought {\n"
    "  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
    "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
    "  goal g5 = [g1, g4];\n"
    "}"))

(def %fixture-doc-tie
  (string-append
    "thought {\n"
    "  hole g1 = [root] : solved(\"gate:ready:ok\");\n"
    "  goal g2 = [g1];\n"
    "}"))

(def (%make-openai-tg-req (cmode : :string) (epoch : :fixnum))
  (hash ("thinking_grammar" "thought-graph-ast")
        ("completeness_mode" cmode)
        ("lineage_epoch" epoch)
        ("feature_tokens" '("denom" "nonzero" "bound" "152KiB"))
        ("thought_graph"
         (hash ("goal_id" "g5")
               ("initial_skeleton" %fixture-doc-clear)
               ("thought_source" %fixture-doc-clear)
               ("final_answer" "Certified 152 KiB bound via gossip L0.")
               ("spec" (hash ("subsumes" '())
                             ("implies" '(("within" "certified_bound")))
                             ("contradicts" '(("nonzero" "zero")))
                             ("ground_facts" '(("denom" "nonzero" "true")
                                               ("bound" "certified_bound" "152KiB")))))))))

(def (%make-mock-sse-emitter-pair)
  (let ((chunks-b (box '())))
    (values
      (lambda (_w _idx)
        (let-values (((em raw) (make-sync-buffer-span-emitter-iface)))
          (set-box! chunks-b (cons raw (unbox chunks-b)))
          (values em raw)))
      (lambda (_raw) 1)
      chunks-b)))

(def byzantine-gossip-serving-plane-pbt-test
  (test-suite "Law #6 Zero-Authority Super-Byzantine Gossip Serving Plane Red-Blue PBT"

    (test-case "1. Super-Byzantine Sybil immunity & Cross-Silicon Tier-C 2*eps_hw reconciliation"
      (reset-byzantine-gossip-serving-telemetry!)
      (reset-thought-graph-serving-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (let* ((sp-clear (%fixture-spec-clear))
             (sp-tie   (%fixture-spec-tie))
             (_nd      (configure-byzantine-gossip-mesh-node!
                         "metal-target-0" (list sp-clear sp-tie)
                         silicon-profile: 'apple-metal-fp16
                         host-cap-ceiling: #b0111
                         min-rev-epoch: 1)))
        (let-values (((ok1 _r1 cap-clear)
                      (export-certified-thought-lemma-capsule
                        %fixture-doc-clear sp-clear min-logit-margin-milli: 52))
                     ((ok2 _r2 cap-tie)
                      (export-certified-thought-lemma-capsule
                        %fixture-doc-tie sp-tie min-logit-margin-milli: 18)))
          (check ok1 => #t)
          (check ok2 => #t)
          (let* ((env-sybil (pack-byzantine-capsule-gossip-envelope
                              cap-clear sender-id: "sybil-coalition"
                              peer-votes: 99999 verify-cost-us: 20
                              feature-tokens: '("denom" "nonzero" "bound" "152KiB")
                              claimed-logit-milli: 18495))
                 (env-clear (pack-byzantine-capsule-gossip-envelope
                              cap-clear sender-id: "ascend-davinci-scout"
                              peer-votes: 0 verify-cost-us: 20
                              feature-tokens: '("denom" "nonzero" "bound" "152KiB")
                              claimed-logit-milli: 18400))
                 (env-tie   (pack-byzantine-capsule-gossip-envelope
                              cap-tie sender-id: "ascend-davinci-scout"
                              peer-votes: 0 verify-cost-us: 20
                              feature-tokens: '("gate" "ready" "ok")
                              claimed-logit-milli: 18400))
                 (o-sybil (admit-server-gossip-capsule! env-sybil local-logit-milli: 18400))
                 (o-clear (admit-server-gossip-capsule! env-clear local-logit-milli: 18414))
                 (o-tie   (admit-server-gossip-capsule! env-tie   local-logit-milli: 18414))
                 (th      (byzantine-gossip-serving-telemetry-hash)))
            ;; Red: 99999 peer votes strictly ignored & >2*eps_hw drift rejected
            (check (byzantine-capsule-admit-outcome-admitted? o-sybil) => #f)
            (check (byzantine-capsule-admit-outcome-tier-c-route o-sybil) => 'byzantine-logit-drift-exceeds-2eps)
            (check (fx>= (hash-get th "peer_votes_ignored") 99999) => #t)
            (check (hash-get th "admit_rejected") => 1)
            ;; Blue: honest Ascend->Metal drift (14 <= 30) zero false slash!
            (check (byzantine-capsule-admit-outcome-admitted? o-clear) => #t)
            (check (byzantine-capsule-admit-outcome-tier-c-route o-clear) => 'tier-c-zero-rereason-l0-seeded)
            (check (byzantine-capsule-admit-outcome-admitted? o-tie) => #t)
            (check (byzantine-capsule-admit-outcome-tier-c-route o-tie) => 'tier-c-tie-band-1wave-reanchor)
            (check (hash-get th "admit_ok") => 2)
            (check (hash-get th "tier_c_l0_seeded") => 1)
            (check (hash-get th "tier_c_tie_reanchors") => 1)))))

    (test-case "2. Gossip-seeded capsule serves OpenAI 0-GPU warm L0 hit & pressure rescue"
      (let* ((req-ok   (%make-openai-tg-req "spec-complete" 1))
             (req-open (%make-openai-tg-req "intent-open" 1))
             (json-b   (box #f)))
        (let-values (((mk-sse wm-fn _chunks) (%make-mock-sse-emitter-pair)))
          ;; Under GPU saturation (`zero-gpu-only?: #t`):
          ;; intent-open MUST fail closed (Autonomy Firewall R2)
          (check (try-serve-openai-thought-graph-request!
                   'mock-resp req-open #t #f "req-open" "kontinuum-test"
                   mk-sse wm-fn
                   zero-gpu-only?: #t
                   write-json-fn: (lambda (_r _st payload) (set-box! json-b payload)))
                 => #f)
          ;; spec-complete MUST rescue with 0 GPU waves directly from gossip-seeded L0!
          (check (try-serve-openai-thought-graph-request!
                   'mock-resp req-ok #t #f "req-gossip-l0" "kontinuum-test"
                   mk-sse wm-fn
                   zero-gpu-only?: #t
                   write-json-fn: (lambda (_r _st payload) (set-box! json-b payload)))
                 => #t)
          (let* ((payload (unbox json-b))
                 (meta    (and (hash-table? payload) (hash-get payload "kontinuum_thought_graph"))))
            (check (hash-table? meta) => #t)
            (check (hash-get meta "warm_l0_short_circuit") => #t)
            (check (hash-get meta "l3_neural_waves") => 0)
            (check (hash-get meta "neural_silence_ratio_pct") => 100)))))

    (test-case "3. Anti-DoS <= 500 us/frame clamp preserves 120 Hz VSync headroom under flood"
      (begin-server-byzantine-gossip-frame! 1200)
      (let ((sp (%fixture-spec-clear)))
        (let-values (((_ok _r cap)
                      (export-certified-thought-lemma-capsule
                        %fixture-doc-clear sp min-logit-margin-milli: 52)))
          (let* ((env-flood (pack-byzantine-capsule-gossip-envelope
                              cap sender-id: "dos-flooder"
                              peer-votes: 1000 verify-cost-us: 25
                              claimed-logit-milli: 18495))
                 (clamped-seen? #f)
                 (min-hr 999999))
            (do ((k 0 (fx+ k 1))) ((fx>= k 36))
              (let ((o (admit-server-gossip-capsule! env-flood local-logit-milli: 18400)))
                (when (eq? (byzantine-capsule-admit-outcome-status o) 'dos-budget-clamped)
                  (set! clamped-seen? #t))
                (set! min-hr (fxmin min-hr (byzantine-capsule-admit-outcome-vsync-headroom-us o)))))
            (check clamped-seen? => #t)
            (check (fx>= min-hr 4333) => #t)
            (check (fx> (hash-get (byzantine-gossip-serving-telemetry-hash) "dos_frame_clamps") 0) => #t)))))

    (test-case "4. Capability confinement & coupled bi-temporal epoch+cone revocation"
      (begin-server-byzantine-gossip-frame! 1200)
      (let ((sp (%fixture-spec-clear)))
        (let-values (((_ok _r cap)
                      (export-certified-thought-lemma-capsule
                        %fixture-doc-clear sp min-logit-margin-milli: 52)))
          ;; Capability escalation (`req-cap #b1000` > `host-cap-ceiling #b0111`) rejected
          (let* ((env-esc (pack-byzantine-capsule-gossip-envelope
                            cap sender-id: "cap-escalator"
                            req-cap: #b1000 revocation-epoch: 1 verify-cost-us: 15
                            claimed-logit-milli: 18400))
                 (o-esc   (admit-server-gossip-capsule! env-esc local-logit-milli: 18400)))
            (check (byzantine-capsule-admit-outcome-admitted? o-esc) => #f)
            (check (byzantine-capsule-admit-outcome-status o-esc) => 'cap-exceeded))
          ;; Coupled bi-temporal epoch + cone revocation invalidates BOTH mesh & FWHT L0 pool
          (let-values (((new-ep rev-cnt) (revoke-server-byzantine-gossip-epoch! #b1111 purge-bitset?: #t)))
            (check (fx>= new-ep 2) => #t)
            (check (fx>= rev-cnt 1) => #t)
            ;; Stale epoch=1 packet MUST now be rejected
            (let* ((env-stale (pack-byzantine-capsule-gossip-envelope
                                cap sender-id: "stale-peer"
                                req-cap: #b0011 revocation-epoch: 1 verify-cost-us: 15
                                claimed-logit-milli: 18400))
                   (o-stale   (admit-server-gossip-capsule! env-stale local-logit-milli: 18400)))
              (check (byzantine-capsule-admit-outcome-admitted? o-stale) => #f)
              (check (byzantine-capsule-admit-outcome-status o-stale) => 'stale-revocation-epoch))
            ;; Previously warm OpenAI request MUST now miss L0 under `zero-gpu-only?: #t`
            (let-values (((mk-sse wm-fn _chunks) (%make-mock-sse-emitter-pair)))
              (check (try-serve-openai-thought-graph-request!
                       'mock-resp (%make-openai-tg-req "spec-complete" new-ep) #t #f
                       "req-post-revoke" "kontinuum-test"
                       mk-sse wm-fn zero-gpu-only?: #t)
                     => #f))))))

    (test-case "5. Zero-consensus CRDT peer sync, Prometheus exposition & zero-mutex hygiene"
      (reset-byzantine-gossip-serving-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (let* ((sp   (%fixture-spec-clear))
             (peer (create-byzantine-capsule-mesh-node
                     "ascend-peer-1" (list sp)
                     silicon-profile: 'ascend-davinci-fp16
                     min-rev-epoch: 1))
             (_dst (configure-byzantine-gossip-mesh-node!
                     "metal-target-1" (list sp)
                     silicon-profile: 'apple-metal-fp16
                     min-rev-epoch: 1)))
        (begin-capsule-mesh-vsync-frame! peer 1200)
        (let-values (((_ok _r cap)
                      (export-certified-thought-lemma-capsule
                        %fixture-doc-clear sp min-logit-margin-milli: 52)))
          (let* ((env (pack-byzantine-capsule-gossip-envelope
                        cap sender-id: "ascend-peer-1"
                        verify-cost-us: 20
                        feature-tokens: '("denom" "nonzero" "bound" "152KiB")
                        claimed-logit-milli: 18400))
                 (_pa (admit-gossip-capsule-into-mesh-node! peer env local-logit-milli: 18400))
                 (rep (sync-server-gossip-from-peer! peer local-logit-milli: 18412))
                 (plines (telemetry-prometheus-lines ByzantineGossipServingCollector.))
                 (ptext  (apply string-append plines))
                 (src    (read-file-string "server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane.ss")))
            (check (byzantine-capsule-gossip-sync-report-crdt-joined? rep) => #t)
            (check (byzantine-capsule-gossip-sync-report-capsules-synced rep) => 1)
            (check (byzantine-capsule-gossip-sync-report-capsules-rejected rep) => 0)
            (check (byzantine-capsule-gossip-sync-report-bitsets-converged? rep) => #t)
            (check (fx>= (byzantine-capsule-gossip-sync-report-dst-headroom-us rep) 4333) => #t)
            (check (%str-contains? ptext "byzantine_gossip_admit_ok") => #t)
            (check (%str-contains? ptext "byzantine_gossip_crdt_sync_joins") => #t)
            (check (%str-contains? src "(make-mutex") => #f)
            (check (%str-contains? src "(mutex-lock!") => #f)))))))
