;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/byzantine-gossip-wire-serving-pbt-test
;;; Feature:   Red-Blue PBT for Cross-Node Wire Transport & Zero-Mutex HTTP
;;;            Endpoints (`/v1/emmu/gossip/*`) of Zero-Authority Super-Byzantine
;;;            Proof-Carrying Capsule Gossip (`48.01` & `01.04`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-wire-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export byzantine-gossip-wire-serving-pbt-test)

(def (%make-wire-test-spec)
  (make-ascent-think-spec
    '() '((within certified_bound)) '((nonzero zero))
    '((denom nonzero true) (bound certified_bound 152KiB))))

(def (%make-wire-test-source)
  (string-append
    "thought {\n"
    "  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
    "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
    "  goal g5 = [g1, g4];\n"
    "}"))

(def (%export-wire-test-capsule (spec : ascent-think-spec)
                                (margin-milli : :fixnum := 48)
                                (epoch : :fixnum := 1))
  (let-values (((ok? _rsn cap)
                (export-certified-thought-lemma-capsule
                  (%make-wire-test-source)
                  spec
                  source-model-id: "Scout-4B-Ascend-DaVinci"
                  source-silicon-tier: 'tier-c-heterogeneous
                  lineage-epoch: epoch
                  min-logit-margin-milli: margin-milli)))
    (unless ok?
      (error "Expected honest capsule export to succeed" _rsn))
    cap))

(def (%make-l0-probe-pair (spec : ascent-think-spec) (ftoks : :list) (epoch : :fixnum := 1))
  (let ((req (hash ("thinking_grammar" "thought-graph-ast")
                   ("completeness_mode" "spec-complete")
                   ("lineage_epoch" epoch)
                   ("feature_tokens" (map (lambda (t)
                                            (if (symbol? t) (symbol->string t) t))
                                          ftoks))))
        (pl  (make-thought-graph-turn-payload
               spec 'g5 "" (%make-wire-test-source) "Certified." '() ftoks 0 48)))
    (values req pl)))

(def (%flip-hex-char (s : :string) (idx : :fixnum))
  (let* ((cp (string-copy s))
         (ch (string-ref cp idx)))
    (string-set! cp idx (if (char=? ch #\0) #\1 #\0))
    cp))

(def (%read-source-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc))))))))

(def (%has-substr? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let lp ((i 0))
      (cond
        ((> (+ i nlen) hlen) #f)
        ((string=? (substring hay i (+ i nlen)) needle) #t)
        (else (lp (+ i 1)))))))

(def byzantine-gossip-wire-serving-pbt-test
  (test-suite "Cross-Node Wire Transport for Zero-Authority Super-Byzantine Capsule Gossip"

    (test-case "1. Wire codec round-trip, CRC32C tamper rejection & 2 KiB oversize clamp"
      (let* ((spec ( %make-wire-test-spec ))
             (cap  (%export-wire-test-capsule spec 48 1))
             (env  (pack-byzantine-capsule-gossip-envelope
                     cap
                     sender-id: "ascend-node-a"
                     req-cap: #b0011
                     revocation-epoch: 1
                     peer-votes: 42
                     verify-cost-us: 20
                     feature-tokens: '(tok-auth tok-policy 7)
                     footprint-mask: #b0001
                     claimed-logit-milli: 18400))
             (wire-json (byzantine-gossip-envelope->wire-json env))
             (wire-h    (byzantine-gossip-envelope->wire-hash env)))
        (check (<= (hash-get wire-h "pcm_bytes") +byzantine-gossip-wire-max-bytes+) => #t)
        (check (<= (hash-get wire-h "capsule_bytes") +byzantine-gossip-wire-max-bytes+) => #t)
        (let-values (((dec reason) (wire-json->byzantine-gossip-envelope wire-json)))
          (check reason => 'ok)
          (check (byzantine-capsule-gossip-envelope? dec) => #t)
          (check (byzantine-capsule-gossip-envelope-claimed-logit-milli dec) => 18400)
          (check (byzantine-capsule-gossip-envelope-feature-tokens dec) => '(tok-auth tok-policy 7)))
        ;; Flip 1 hex nibble in capsule wire bytes -> CRC32C mismatch fail-closed
        (let ((tampered (hash-copy wire-h)))
          (hash-put! tampered "capsule_wire_hex"
                     (%flip-hex-char (hash-get wire-h "capsule_wire_hex") 2))
          (let-values (((dec2 r2) (wire-hash->byzantine-gossip-envelope tampered)))
            (check dec2 => #f)
            (check r2 => 'wire-crc32c-mismatch)))
        ;; Oversized wire payload (> 2048 B -> > 4096 hex chars) -> fail-closed
        (let ((huge (hash-copy wire-h)))
          (hash-put! huge "capsule_wire_hex" (make-string 4200 #\a))
          (let-values (((dec3 r3) (wire-hash->byzantine-gossip-envelope huge)))
            (check dec3 => #f)
            (check r3 => 'wire-capsule-hex-invalid-or-oversized)))))

    (test-case "2. HTTP /v1/emmu/gossip/admit cross-silicon 2*eps_hw, 99999-vote Sybil immunity & L0 seeding"
      (reset-emmu-session-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (let* ((spec  (%make-wire-test-spec))
             (_nd   (configure-byzantine-gossip-mesh-node!
                      "metal-node-b" (list spec)
                      silicon-profile: 'apple-metal-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: 1))
             (cap   (%export-wire-test-capsule spec 48 1))
             (ftoks '(req-auth req-exec))
             (env   (pack-byzantine-capsule-gossip-envelope
                      cap
                      sender-id: "ascend-node-a"
                      req-cap: #b0011
                      revocation-epoch: 1
                      peer-votes: 99999
                      verify-cost-us: 25
                      feature-tokens: ftoks
                      footprint-mask: #b0001
                      claimed-logit-milli: 18400))
             (body  (tl-to-json
                      (hash ("tenant_domain" 1)
                            ("local_logit_milli" 18412)
                            ("local_lineage_epoch" 1)
                            ("envelope" (byzantine-gossip-envelope->wire-hash env))))))
        (let-values (((probe-req probe-pl) (%make-l0-probe-pair spec ftoks 1)))
          ;; Before admission, L0 pool is cold
          (check (probe-server-thought-graph-l0-warm? probe-req probe-pl) => #f)
          (let-values (((code _ct resp-str)
                        (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/admit" body)))
            (let ((rj (tl-parse-json resp-str)))
              (check code => 200)
              (check (hash-get rj "ok") => #t)
              (check (hash-get rj "admitted") => #t)
              (check (hash-get rj "tier_c_route") => "tier-c-zero-rereason-l0-seeded")
              (check (>= (hash-get rj "votes_ignored") 99999) => #t)))
          ;; After wire admission, local L0 pool is immediately warm!
          (check (probe-server-thought-graph-l0-warm? probe-req probe-pl) => #t))
        ;; Forged drift (> 2*eps_hw = 24) rejected with HTTP 422
        (let* ((bad-drift (tl-to-json
                            (hash ("tenant_domain" 1)
                                  ("local_logit_milli" 18500)
                                  ("local_lineage_epoch" 1)
                                  ("envelope" (byzantine-gossip-envelope->wire-hash env))))))
          (let-values (((code2 _ct2 resp2)
                        (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/admit" bad-drift)))
            (let ((rj2 (tl-parse-json resp2)))
              (check code2 => 422)
              (check (hash-get rj2 "admitted") => #f))))
        ;; Capability violation (#b1111 > #b0111) rejected with HTTP 403
        (let* ((cap-env (pack-byzantine-capsule-gossip-envelope
                          cap req-cap: #b1111 revocation-epoch: 1 verify-cost-us: 20))
               (cap-body (tl-to-json
                           (hash ("tenant_domain" 1)
                                 ("envelope" (byzantine-gossip-envelope->wire-hash cap-env))))))
          (let-values (((code3 _ct3 resp3)
                        (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/admit" cap-body)))
            (let ((rj3 (tl-parse-json resp3)))
              (check code3 => 403)
              (check (hash-get rj3 "status") => "cap-exceeded"))))))

    (test-case "3. Portable GET /state + POST /sync wire convergence & phantom bitset immunity"
      (reset-emmu-session-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (let* ((spec   (%make-wire-test-spec))
             (node-a (configure-byzantine-gossip-mesh-node!
                       "ascend-peer-a" (list spec)
                       silicon-profile: 'ascend-davinci-fp16
                       host-cap-ceiling: #b0111
                       min-rev-epoch: 1))
             (cap    (%export-wire-test-capsule spec 48 1))
             (ftoks  '(sync-tok-a sync-tok-b))
             (env    (pack-byzantine-capsule-gossip-envelope
                       cap
                       sender-id: "ascend-peer-a"
                       req-cap: #b0011
                       revocation-epoch: 1
                       peer-votes: 500
                       verify-cost-us: 20
                       feature-tokens: ftoks
                       footprint-mask: #b0001
                       claimed-logit-milli: 18400))
             (_ad    (admit-server-gossip-capsule!
                       env node-opt: node-a local-logit-milli: 18400 local-lineage-epoch: 1)))
        ;; Export portable wire state from Node A via HTTP GET /v1/emmu/gossip/state
        (let-values (((st-code _st-ct st-body)
                      (dispatch-emmu-unified-wave-route "GET" "/v1/emmu/gossip/state" "")))
          (check st-code => 200)
          (let ((exported-state (tl-parse-json st-body)))
            (check (hash-get exported-state "node_id") => "ascend-peer-a")
            (check (hash-get exported-state "admitted_bitset_count") => 1)
            ;; Now switch local server to a brand-new cold Metal Node B (ZERO shared heap state!)
            (reset-default-thought-graph-fwht-pool! 1)
            (configure-byzantine-gossip-mesh-node!
              "metal-peer-b" (list spec)
              silicon-profile: 'apple-metal-fp16
              host-cap-ceiling: #b0111
              min-rev-epoch: 1)
            (let-values (((probe-req probe-pl) (%make-l0-probe-pair spec ftoks 1)))
              (check (probe-server-thought-graph-l0-warm? probe-req probe-pl) => #f)
              ;; Push Node A's JSON wire state to Node B via POST /v1/emmu/gossip/sync
              (let-values (((sy-code _sy-ct sy-body)
                            (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/sync" st-body)))
                (let ((syj (tl-parse-json sy-body)))
                  (check sy-code => 200)
                  (check (hash-get syj "ok") => #t)
                  (check (hash-get syj "capsules_synced") => 1)
                  (check (hash-get syj "capsules_rejected") => 0)
                  (check (hash-get syj "unverified_bits_ignored") => 0)
                  (check (hash-get syj "bitsets_converged") => #t)
                  (check (hash-get syj "dst_admitted_count") => 1)))
              ;; Node B's L0 pool is now warm strictly from verified wire gossip!
              (check (probe-server-thought-graph-l0-warm? probe-req probe-pl) => #t))
            ;; Super-Byzantine Phantom Bitset Attack: claim 3 extra bits WITHOUT capsules!
            (let* ((evil-state (hash-copy exported-state)))
              (hash-put! evil-state "bitset_words"
                         (cons (hash ("word" 7) ("bits" #b111))
                               (hash-get exported-state "bitset_words")))
              (let-values (((ev-code _ev-ct ev-body)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/sync" (tl-to-json evil-state))))
                (let ((evj (tl-parse-json ev-body)))
                  (check ev-code => 200)
                  (check (hash-get evj "unverified_bits_ignored") => 3)
                  (check (hash-get evj "bitsets_converged") => #f)
                  (check (hash-get evj "dst_admitted_count") => 1))))))))

    (test-case "4. HTTP /frame anti-DoS 429 clamp, /revoke coupled epoch fence & /metrics"
      (reset-emmu-session-telemetry!)
      (reset-default-thought-graph-fwht-pool! 1)
      (let* ((spec (%make-wire-test-spec))
             (_nd  (configure-byzantine-gossip-mesh-node!
                     "metal-dos-node" (list spec)
                     silicon-profile: 'apple-metal-fp16
                     host-cap-ceiling: #b0111
                     min-rev-epoch: 1))
             (cap  (%export-wire-test-capsule spec 48 1))
             (env  (pack-byzantine-capsule-gossip-envelope
                     cap req-cap: #b0011 revocation-epoch: 1 verify-cost-us: 25
                     feature-tokens: '(dos-tok) footprint-mask: #b0001 claimed-logit-milli: 18400))
             (ad-body (tl-to-json
                        (hash ("tenant_domain" 1)
                              ("local_logit_milli" 18412)
                              ("local_lineage_epoch" 1)
                              ("envelope" (byzantine-gossip-envelope->wire-hash env))))))
        ;; Start fresh 120Hz frame via POST /v1/emmu/gossip/frame
        (let-values (((fc _fct fb)
                      (dispatch-emmu-unified-wave-route
                        "POST" "/v1/emmu/gossip/frame" (tl-to-json (hash ("fg_slice_us" 1200))))))
          (check fc => 200)
          (check (>= (hash-get (tl-parse-json fb) "vsync_headroom_us") 4333) => #t))
        ;; Flood 25 packets (25 * 25 us = 625 us > 500 us budget -> HTTP 429 clamp!)
        (let ((clamped 0) (min-hr 999999))
          (do ((i 0 (+ i 1))) ((>= i 25))
            (let-values (((c _ct b)
                          (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/admit" ad-body)))
              (let ((j (tl-parse-json b)))
                (when (= c 429) (set! clamped (+ clamped 1)))
                (set! min-hr (min min-hr (hash-get j "vsync_headroom_us"))))))
          (check (> clamped 0) => #t)
          (check (>= min-hr 4333) => #t))
        ;; Coupled revocation via POST /v1/emmu/gossip/revoke
        (let-values (((rc _rct rb)
                      (dispatch-emmu-unified-wave-route
                        "POST" "/v1/emmu/gossip/revoke"
                        (tl-to-json (hash ("tenant_domain" 1)
                                          ("dirty_cone_mask" #b1111)
                                          ("purge_bitset" #t))))))
          (let ((rj (tl-parse-json rb)))
            (check rc => 200)
            (check (>= (hash-get rj "new_epoch") 2) => #t)
            (check (>= (hash-get rj "revoked_slots") 1) => #t)))
        ;; Fresh frame + stale epoch-1 capsule -> HTTP 403 stale-revocation-epoch
        (dispatch-emmu-unified-wave-route
          "POST" "/v1/emmu/gossip/frame" (tl-to-json (hash ("fg_slice_us" 1200))))
        (let-values (((sc _sct sb)
                      (dispatch-emmu-unified-wave-route "POST" "/v1/emmu/gossip/admit" ad-body)))
          (let ((sj (tl-parse-json sb)))
            (check sc => 403)
            (check (hash-get sj "status") => "stale-revocation-epoch")))
        ;; GET /v1/emmu/gossip/metrics reflects all counters cleanly
        (let-values (((mc _mct mb)
                      (dispatch-emmu-unified-wave-route "GET" "/v1/emmu/gossip/metrics" "")))
          (let ((mj (tl-parse-json mb)))
            (check mc => 200)
            (check (>= (hash-get mj "dos_frame_clamps") 1) => #t)
            (check (>= (hash-get mj "epoch_cone_revocations") 1) => #t)))))

    (test-case "5. Zero-mutex & architecture hygiene on byzantine-gossip-wire-serving.ss"
      (let ((src (%read-source-text "server/http-plane/byzantine-gossip-wire-serving.ss")))
        (check (%has-substr? src "make-mutex") => #f)
        (check (%has-substr? src "mutex-lock!") => #f)))))
