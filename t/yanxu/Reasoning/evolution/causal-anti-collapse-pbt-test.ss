;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Top-Level `Reasoning`-Driven Live Causal Anti-Collapse Governor
;;; (`t/yanxu/Reasoning/evolution/causal-anti-collapse-pbt-test.ss`).
;;;
;;; Verifies all formal laws from `ReasoningCausalAntiCollapseSafety.lean` and
;;; `reasoning_causal_anti_collapse_spec.qnt` directly against the live Scheme
;;; feature `(evolution +causal-anti-collapse)`.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/types
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/policy-spec
        :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/objects
        (rename-in :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/interface
                   (Feature CausalAntiCollapseFeature))
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
                 FullRtWorkerFeatures. full-rt-feature-enabled?)
        :tao3k/kontinuum/runtime/config/features/policy-envelope/objects
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.))

(export causal-anti-collapse-pbt-test)

(def causal-anti-collapse-pbt-test
  (test-suite "Top-Level Reasoning Causal Anti-Collapse Governor PBT"

    (test-case "structural skeleton normalization catches template-increment loops at high uniq16"
      (check (string=? (causal-skeleton-normalize "L1-s29-s30-s31")
                       (causal-skeleton-normalize "L1-s40-s41-s42"))
             => #t)
      (check (string=? (causal-skeleton-normalize "### 4. 分析方案步骤")
                       (causal-skeleton-normalize "### 5. 分析方案步骤"))
             => #t)
      (let ((s (create-causal-anti-collapse-session #f)))
        (causal-anti-collapse-observe-piece! s "### 4. 分析方案步骤。")
        (let ((v1 (causal-anti-collapse-step-wave! s #f #f 12 100)))
          (check (causal-anti-collapse-verdict-novel-clause? v1) => #t)
          (check (causal-anti-collapse-verdict-stagnant? v1) => #f)
          (check (= (causal-anti-collapse-verdict-damping-delta v1) 0.0) => #t))
        ;; Incrementing template number triggers structural skeleton loop even with uniq16 = 14!
        (causal-anti-collapse-observe-piece! s "### 5. 分析方案步骤。")
        (let ((v2 (causal-anti-collapse-step-wave! s #f #f 14 101)))
          (check (causal-anti-collapse-verdict-skeleton-loop? v2) => #t)
          (check (causal-anti-collapse-verdict-stagnant? v2) => #t)
          (check (>= (causal-anti-collapse-verdict-damping-delta v2) 14.0) => #t))))

    (test-case "decaying repulsion breaks wave t+1 snap-back and rehabilitates cleanly on novel clause"
      (check (= (causal-decaying-repulsion-delta 0 #t) 14.0) => #t)
      (check (= (causal-decaying-repulsion-delta 1 #t) 7.0) => #t)
      (check (= (causal-decaying-repulsion-delta 2 #t) 4.5) => #t)
      (check (= (causal-decaying-repulsion-delta 3 #t) 2.5) => #t)
      (check (= (causal-decaying-repulsion-delta 4 #t) 0.0) => #t)
      (check (= (causal-decaying-repulsion-delta 1 #f) 0.0) => #t)
      (let ((s (create-causal-anti-collapse-session #f)))
        ;; Trigger periodic attractor on token 4242 -> registers age=0 (14.0 nats)
        (let ((v0 (causal-anti-collapse-step-wave! s #t #f 3 4242)))
          (check (= (causal-anti-collapse-verdict-damping-delta v0) 14.0) => #t)
          (check (memv 4242 (causal-anti-collapse-verdict-active-damped-toks v0)) => '(4242)))
        ;; Wave t+1 (non-periodic): decaying repulsion still resists snap-back at 7.0 nats!
        (let ((v1 (causal-anti-collapse-step-wave! s #f #f 10 -1)))
          (check (= (causal-anti-collapse-verdict-damping-delta v1) 7.0) => #t)
          (check (memv 4242 (causal-anti-collapse-verdict-active-damped-toks v1)) => '(4242)))
        ;; Novel causal clause discovered -> axiom-store-retract-premise! immediately zeroes penalty!
        (causal-anti-collapse-observe-piece! s "量子统一内存带宽与投机解码的耦合边界。")
        (let ((v2 (causal-anti-collapse-step-wave! s #f #f 12 -1)))
          (check (causal-anti-collapse-verdict-rehabilitated? v2) => #t)
          (check (= (causal-anti-collapse-verdict-damping-delta v2) 0.0) => #t)
          (check (null? (causal-anti-collapse-verdict-active-damped-toks v2)) => #t)
          (check (fx= (causal-anti-collapse-verdict-consec-stalls v2) 0) => #t))))

    (test-case "phase exit rehabilitates think-phase bans so zero constraints poison Answer CJK"
      (let ((s (create-causal-anti-collapse-session #t)))
        (causal-anti-collapse-step-wave! s #t #f 2 777)
        (let ((rehab (causal-anti-collapse-on-phase-exit! s)))
          (check (fx>= rehab 1) => #t))
        (let ((v (causal-anti-collapse-step-wave! s #f #f 12 -1)))
          (check (= (causal-anti-collapse-verdict-damping-delta v) 0.0) => #t)
          (check (null? (causal-anti-collapse-verdict-active-damped-toks v)) => #t)
          (check (fx= (causal-anti-collapse-verdict-risk-milli v) 0) => #t))))

    (test-case "healthy prose gets zero perturbation while unrecoverable collapse terminates cleanly"
      (let ((s (create-causal-anti-collapse-session #f)))
        ;; Healthy multi-clause generation: 0.0 damping throughout
        (for-each
          (lambda (cl)
            (causal-anti-collapse-observe-piece! s cl)
            (let ((v (causal-anti-collapse-step-wave! s #f #f 14 -1)))
              (check (= (causal-anti-collapse-verdict-damping-delta v) 0.0) => #t)
              (check (causal-anti-collapse-verdict-unrecoverable-stop? v) => #f)))
          '("第一段分析专家常驻分层与内存带宽的关系。"
            "第二段说明统一内存零拷贝对首字延迟的收益。"
            "第三段给出实测曲线与形式化证明的对应关系。"))
        ;; Sustained unrecoverable hard loop (>= 5 consecutive hard stalls + risk >= 2400)
        (let ((stopped? #f))
          (do ((i 0 (fx+ i 1))) ((fx>= i 6))
            (let ((v (causal-anti-collapse-step-wave! s #t #t 2 888)))
              (when (causal-anti-collapse-verdict-unrecoverable-stop? v)
                (set! stopped? #t))))
          (check stopped? => #t))))

    (test-case "rolling Shannon novelty gate blocks 1-char mutation bypass, extracts subspace core, and halts finite fuzzy loop"
      (check (causal-clause-genuinely-novel? #f #f 8200 7800) => #t)
      (check (causal-clause-genuinely-novel? #f #f 3400 7800) => #f)
      (check (causal-clause-genuinely-novel? #f #f 6500 2500) => #f)
      (let ((s (create-causal-anti-collapse-session #f)))
        ;; Feed a 7-token fuzzy/synonym-mutated loop (`[10 11 12 13 14 15 16]` with 1-token swaps)
        (let ((halted? #f)
              (saw-sub? #f))
          (do ((rep 0 (fx+ rep 1))) ((fx>= rep 20))
            (let ((pat (list 10 11 12 13 14 (fx+ 15 (fxmodulo rep 2)) 16)))
              (for-each (lambda (tk) (causal-anti-collapse-observe-token! s tk)) pat))
            ;; Every clause has a slightly different string (1-char mutation!), trying to bypass exact/skeleton hash!
            (causal-anti-collapse-observe-piece! s (string-append "通过 4-gram 识别模式变体" (number->string rep) "。"))
            (let ((v (causal-anti-collapse-step-wave! s #f #f 9 10)))
              (when (pair? (causal-anti-collapse-verdict-subspace-ban-toks v))
                (set! saw-sub? #t))
              (when (causal-anti-collapse-verdict-unrecoverable-stop? v)
                (set! halted? #t))))
          (check saw-sub? => #t)
          (check halted? => #t)
          (check (fx>= (causal-anti-collapse-session-collapse-debt s) +causal-collapse-debt-limit+) => #t))))

    (test-case "two-tier POO JSON prototype hides sealed invariants and enforces atomic patch envelope"
      (causal-policy-reset-default!)
      (let* ((json-str (causal-policy-project-tunable-json))
             (parsed   (string->json json-str (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t)))
             (tun      (hash-get parsed "tunable")))
        ;; Tier 1: ALL 6 tunable keys are visible to the LLM
        (for-each
          (lambda (k) (check (hash-key? tun k) => #t))
          +causal-tunable-json-keys+)
        ;; Tier 2: ZERO sealed invariant keys leak into the LLM JSON projection!
        (for-each
          (lambda (k)
            (check (hash-key? tun k) => #f)
            (check (hash-key? parsed k) => #f))
          +causal-sealed-json-keys+))
      ;; Valid partial JSON patch updates ONLY supplied tunable fields and preserves sealed invariants
      (let-values (((ok? rsn) (causal-policy-apply-json-patch!
                                "{\"damping_margin_nats\": 2.75, \"subspace_ttl_waves\": 4, \"collapse_debt_limit\": 18}")))
        (check ok? => #t)
        (check rsn => 'accepted)
        (let ((p (current-causal-anti-collapse-policy)))
          (check (= (causal-anti-collapse-policy-damping-margin-nats p) 2.75) => #t)
          (check (causal-anti-collapse-policy-subspace-ttl-waves p) => 4)
          (check (causal-anti-collapse-policy-collapse-debt-limit p) => 18)
          ;; Sealed invariants remain untouched!
          (check (= (causal-anti-collapse-policy-hard-max-delta-nats p) 14.0) => #t)
          (check (causal-anti-collapse-policy-hard-min-d3-severe-bp p) => 3800)
          (check (causal-anti-collapse-policy-eos-escape-excluded? p) => #t)))
      ;; Adversarial patch touching a sealed invariant is strictly rejected (zero mutation!)
      (let-values (((ok? rsn) (causal-policy-apply-json-patch!
                                "{\"hard_max_delta_nats\": 99.0, \"subspace_ttl_waves\": 2}")))
        (check ok? => #f)
        (check rsn => 'sealed-key-forbidden)
        (check (causal-anti-collapse-policy-subspace-ttl-waves (current-causal-anti-collapse-policy)) => 4))
      ;; Unknown key is strictly rejected
      (let-values (((ok? rsn) (causal-policy-apply-json-patch! "{\"unknown_knob\": 1}")))
        (check ok? => #f)
        (check rsn => 'unknown-key-rejected))
      ;; Out-of-envelope tunable value is strictly rejected (all-or-nothing!)
      (let-values (((ok? rsn) (causal-policy-apply-json-patch!
                                "{\"collapse_debt_limit\": 999, \"subspace_ttl_waves\": 5}")))
        (check ok? => #f)
        (check rsn => 'out-of-envelope)
        (check (causal-anti-collapse-policy-collapse-debt-limit (current-causal-anti-collapse-policy)) => 18)
        (check (causal-anti-collapse-policy-subspace-ttl-waves (current-causal-anti-collapse-policy)) => 4))
      ;; Silicon-adaptive damping lifts 4.65-nat and 8.04-nat wells within sealed 14.0 ceiling, 0.0 when healthy
      (check (= (causal-policy-adaptive-delta #f 8.04) 0.0) => #t)
      (check (> (causal-policy-adaptive-delta #t 4.65) 4.65) => #t)
      (check (<= (causal-policy-adaptive-delta #t 20.0) 14.0) => #t)
      (causal-policy-reset-default!))

    (test-case "Yuanxu feature assembly declaratively wires top-level reasoning into FullRtWorkerFeatures."
      (check (object? CausalAntiCollapseFeature) => #t)
      (check (full-rt-feature-enabled? 'causal-anti-collapse) => #t)
      (check (object? (.@ FullRtWorkerFeatures. causal-anti-collapse)) => #t)
      (check (.@ (.@ FullRtWorkerFeatures. causal-anti-collapse) zero-extra-gpu-waves?) => #t))

    (test-case "exact suffix-echo precision never bans high-frequency non-echo function words"
      (let ((s (create-causal-anti-collapse-session #f)))
        ;; Feed 40 tokens where token `99` (like CJK `的`/`，`) appears 10 times with unique neighbors!
        (let lp ((i 0))
          (when (fx< i 10)
            (causal-anti-collapse-observe-token! s (fx+ 1000 (fx* i 3)))
            (causal-anti-collapse-observe-token! s (fx+ 1001 (fx* i 3)))
            (causal-anti-collapse-observe-token! s 99)
            (causal-anti-collapse-observe-token! s (fx+ 1002 (fx* i 3)))
            (lp (fx+ i 1))))
        ;; Non-echo frequent token `99` MUST NOT be banned!
        (let ((bans (causal-anti-collapse-extract-suffix-echo-bans s min-suffix-len: 3)))
          (check (not (memv 99 bans)) => #t))
        ;; Now feed an exact 3-token suffix match `(1000 1001 99)` -> exact echo continuation `1002` IS caught!
        (causal-anti-collapse-observe-token! s 1000)
        (causal-anti-collapse-observe-token! s 1001)
        (causal-anti-collapse-observe-token! s 99)
        (let ((bans2 (causal-anti-collapse-extract-suffix-echo-bans s min-suffix-len: 3)))
          (check (and (memv 1002 bans2) #t) => #t))))

    (test-case "recent-32 liveness gate eliminates stale 96-token sliding-window false truncation"
      (check (causal-next-collapse-debt 10 #f #f #f 3600 (current-causal-anti-collapse-policy) recent32-d3-bp: 7600) => 10)
      (check (causal-next-collapse-debt 10 #f #f #t 3600 (current-causal-anti-collapse-policy) recent32-d3-bp: 7600) => 8)
      (check (causal-liveness-hard-stop? #f 30 18 7600) => #f)
      (check (causal-next-collapse-debt 10 #f #f #f 3200 (current-causal-anti-collapse-policy) recent32-d3-bp: 3200) => 12)
      (check (causal-liveness-hard-stop? #f 18 18 3200) => #t)
      (check (causal-liveness-hard-stop? #t 30 18 3200) => #f))

    (test-case "pre-collapse tendency self-adapts while coherent and revokes LLM JSON patch on collapse"
      (causal-policy-reset-default!)
      (check (causal-classify-regime 6800 6600 2800 1200) => 'pre-collapse-tendency)
      (check (causal-classify-regime 3400 3200 4000 2000) => 'collapsed)
      (check (causal-classify-regime 8400 8500 500 0) => 'healthy)
      ;; Collapsed model (`d3=3400 < 5500`) is mathematically revoked from applying LLM JSON patches
      (let-values (((ok? rsn) (causal-policy-apply-coherent-json-patch! "{\"damping_margin_nats\": 3.0}" 3400 3200)))
        (check ok? => #f)
        (check rsn => 'coherence-gate-revoked))
      ;; Coherent pre-collapse model (`d3=6800 >= 5500`) CAN adjust bounded Tier-1 knobs
      (let-values (((ok2? rsn2) (causal-policy-apply-coherent-json-patch! "{\"damping_margin_nats\": 2.75}" 6800 6600)))
        (check ok2? => #t)
        (check rsn2 => 'accepted))
      ;; Online bounded self-adaptation stays strictly inside [0.5, 4.0]
      (let ((m1 (causal-policy-self-adapt-margin 3.8 'pre-collapse-tendency))
            (m2 (causal-policy-self-adapt-margin 3.5 'healthy)))
        (check (and (fl>= m1 0.5) (fl<= m1 4.0)) => #t)
        (check (fl< m2 3.5) => #t))
      (causal-policy-reset-default!))

    (test-case "Runtime.config policy-envelope LALR(1) flat-JSON gate, atomic rollback & declarative HTTP route"
      (let* ((pe (.@ IdwrMeshGatewayFeatures. policy-envelope))
             (cell (create-policy-envelope-cell
                     'test-pbt-envelope
                     (list (make-policy-field-spec "damping_margin_nats" 'flonum 0.5 4.0 1.75)
                           (make-policy-field-spec "subspace_ttl_waves"  'fixnum 1   6   3))
                     '("hard_max_delta_nats" "eos_escape_excluded")
                     CausalAntiCollapseSealedCore.)))
        (policy-envelope-register! cell)
        ;; Valid flat JSON accepted via compiled `:gerbil-parser` LALR(1) grammar
        (let-values (((ok1? _r1) (policy-envelope-cell-apply-json-patch! cell "{\"damping_margin_nats\": 2.5}")))
          (check ok1? => #t)
          (check (policy-envelope-cell-gen cell) => 1))
        ;; Nested object, array, duplicate key, sealed key, and coherence revocation all rejected fail-closed
        (let-values (((ok2? _r2) (policy-envelope-cell-apply-json-patch! cell "{\"damping_margin_nats\": {\"bad\": 1}}")))
          (check ok2? => #f))
        (let-values (((ok3? r3) (policy-envelope-cell-apply-json-patch! cell "{\"damping_margin_nats\": 1.5, \"damping_margin_nats\": 2.0}")))
          (check ok3? => #f)
          (check r3 => 'duplicate-json-key))
        (let-values (((ok4? r4) (policy-envelope-cell-apply-json-patch! cell "{\"hard_max_delta_nats\": 99.0}")))
          (check ok4? => #f)
          (check r4 => 'sealed-key-forbidden))
        (let-values (((ok5? r5) (policy-envelope-cell-apply-json-patch! cell "{\"subspace_ttl_waves\": 4}" coherence-ok?: #f)))
          (check ok5? => #f)
          (check r5 => 'coherence-gate-revoked))
        ;; Atomic rollback restores exact prior snapshot with monotonic generation
        (let-values (((ok-rb? al-rb) (policy-envelope-cell-rollback! cell)))
          (check ok-rb? => #t)
          (check (policy-envelope-cell-gen cell) => 2)
          (check (= (cdr (assoc "damping_margin_nats" al-rb)) 1.75) => #t))
        ;; Pure declarative HTTP feature dispatch serves `/v1/admin/policy-envelope/*`
        (let ((r-get ((.@ pe try-http-route!) "GET" "/v1/admin/policy-envelope/test-pbt-envelope/tunable" "")))
          (check (pair? r-get) => #t)
          (check (car r-get) => "200 OK")
          (check (hash-get (cdr r-get) "ok") => #t))))))
