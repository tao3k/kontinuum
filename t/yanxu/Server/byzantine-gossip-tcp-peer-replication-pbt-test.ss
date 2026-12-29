;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/byzantine-gossip-tcp-peer-replication-pbt-test
;;; Feature:   Loopback TCP/HTTP/1.1 Multi-Node Red-Blue PBT for Cross-Silicon
;;;            Zero-Authority Super-Byzantine Capsule Gossip Replication
;;;            (`48.01` & `01.04`).

(import :std/test
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-lemma-capsule
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-frame-batch-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-byzantine-capsule-mesh
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-wire-serving
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client)

(export byzantine-gossip-tcp-peer-replication-pbt-test)

(def (%make-tcp-test-spec)
  (make-ascent-think-spec
    '() '((within certified_bound)) '((nonzero zero))
    '((denom nonzero true) (bound certified_bound 152KiB))))

(def (%make-tcp-test-source)
  (string-append
    "thought {\n"
    "  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
    "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
    "  goal g5 = [g1, g4];\n"
    "}"))

(def (%make-tcp-alt-source)
  (string-append
    "thought {\n"
    "  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
    "  hole g2 = [g1] : solved(\"bound:within:152KiB\");\n"
    "  goal g5 = [g1, g2];\n"
    "}"))

(def (%export-tcp-capsule (spec : ascent-think-spec)
                          (src : :string)
                          (model-id : :string)
                          (margin-milli : :fixnum := 48)
                          (epoch : :fixnum := 1))
  (let-values (((ok? rsn cap)
                (export-certified-thought-lemma-capsule
                  src
                  spec
                  source-model-id: model-id
                  source-silicon-tier: 'tier-c-heterogeneous
                  lineage-epoch: epoch
                  min-logit-margin-milli: margin-milli)))
    (unless ok?
      (error "Expected honest capsule export to succeed" rsn))
    cap))

(def (%make-tcp-l0-probe (spec : ascent-think-spec)
                         (src : :string)
                         (ftoks : :list)
                         (epoch : :fixnum := 1))
  (let ((req (hash ("thinking_grammar" "thought-graph-ast")
                   ("completeness_mode" "spec-complete")
                   ("lineage_epoch" epoch)
                   ("feature_tokens" (map (lambda (t)
                                            (if (symbol? t) (symbol->string t) t))
                                          ftoks))))
        (pl  (make-thought-graph-turn-payload
               spec 'g5 "" src "Certified." '() ftoks 0 48)))
    (values req pl)))

(def (%read-file-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc))))))))

(def (%str-contains? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let lp ((i 0))
      (cond
        ((> (+ i nlen) hlen) #f)
        ((string=? (substring hay i (+ i nlen)) needle) #t)
        (else (lp (+ i 1)))))))

(def byzantine-gossip-tcp-peer-replication-pbt-test
  (test-suite "Loopback TCP/HTTP Multi-Node Byzantine Gossip Peer Replication"

    (test-case "1. Real TCP bidirectional Ascend <-> Metal CRDT convergence & L0 warming"
      (reset-byzantine-gossip-wire-serving!)
      (let* ((spec   (%make-tcp-test-spec))
             (poolA  (create-thought-fwht-shared-capsule-pool 64 1 1))
             (poolB  (create-thought-fwht-shared-capsule-pool 64 1 1))
             (nodeA  (create-byzantine-capsule-mesh-node
                       "ascend-tcp-node-a" (list spec)
                       silicon-profile: 'ascend-davinci-fp16
                       host-cap-ceiling: #b0111
                       min-rev-epoch: 1))
             (nodeB  (create-byzantine-capsule-mesh-node
                       "metal-tcp-node-b" (list spec)
                       silicon-profile: 'apple-metal-fp16
                       host-cap-ceiling: #b0111
                       min-rev-epoch: 1))
             (lstA   (start-byzantine-gossip-peer-listener! node-opt: nodeA pool-opt: poolA port: 0))
             (lstB   (start-byzantine-gossip-peer-listener! node-opt: nodeB pool-opt: poolB port: 0))
             (portA  (byzantine-gossip-peer-listener-port lstA))
             (portB  (byzantine-gossip-peer-listener-port lstB)))
        (unwind-protect
          (begin
            (check (> portA 0) => #t)
            (check (> portB 0) => #t)
            (check (not (= portA portB)) => #t)

            ;; Open fresh 120Hz verification frames over real TCP on both nodes.
            (let-values (((fcA fhA _rA) (byzantine-gossip-peer-remote-frame! "127.0.0.1" portA fg-slice-us: 1200))
                         ((fcB fhB _rB) (byzantine-gossip-peer-remote-frame! "127.0.0.1" portB fg-slice-us: 1200)))
              (check fcA => 200)
              (check fcB => 200)
              (check (hash-get fhA "ok") => #t)
              (check (hash-get fhB "ok") => #t))

            ;; Push an Ascend capsule to Node A and a distinct Metal capsule to Node B over TCP.
            (let* ((srcA (%make-tcp-test-source))
                   (srcB (%make-tcp-alt-source))
                   (capA (%export-tcp-capsule spec srcA "Scout-4B-Ascend-DaVinci" 48 1))
                   (capB (%export-tcp-capsule spec srcB "Scout-4B-Apple-Metal" 52 1))
                   (ftA  '(tcp-ascend-lemma tier-c-proof))
                   (ftB  '(tcp-metal-lemma  tier-c-proof))
                   (envA (pack-byzantine-capsule-gossip-envelope
                           capA
                           sender-id: "ascend-tcp-node-a"
                           req-cap: #b0011
                           revocation-epoch: 1
                           peer-votes: 500
                           verify-cost-us: 20
                           feature-tokens: ftA
                           footprint-mask: #b0001
                           claimed-logit-milli: 18400))
                   (envB (pack-byzantine-capsule-gossip-envelope
                           capB
                           sender-id: "metal-tcp-node-b"
                           req-cap: #b0011
                           revocation-epoch: 1
                           peer-votes: 500
                           verify-cost-us: 20
                           feature-tokens: ftB
                           footprint-mask: #b0010
                           claimed-logit-milli: 18404)))
              (let-values (((cA hA _pA) (byzantine-gossip-peer-push-envelope!
                                        "127.0.0.1" portA envA
                                        local-logit-milli: 18400 local-lineage-epoch: 1))
                           ((cB hB _pB) (byzantine-gossip-peer-push-envelope!
                                        "127.0.0.1" portB envB
                                        local-logit-milli: 18404 local-lineage-epoch: 1)))
                (check cA => 200)
                (check cB => 200)
                (check (hash-get hA "admitted") => #t)
                (check (hash-get hB "admitted") => #t))

              ;; Before sync, Node B's isolated L0 pool does NOT have Node A's capsule!
              (let-values (((reqA plA) (%make-tcp-l0-probe spec srcA ftA 1))
                           ((reqB plB) (%make-tcp-l0-probe spec srcB ftB 1)))
                (check (probe-server-thought-graph-l0-warm? reqA plA pool-opt: poolB) => #f)
                (check (probe-server-thought-graph-l0-warm? reqB plB pool-opt: poolA) => #f)

                ;; Run real TCP bidirectional sync between Node A and Node B's HTTP/1.1 socket.
                (let-values (((ok? rep)
                              (byzantine-gossip-peer-bidirectional-sync!
                                "127.0.0.1" portB
                                node-opt: nodeA
                                pool-opt: poolA
                                local-logit-milli: 18402
                                local-lineage-epoch: 1)))
                  (check ok? => #t)
                  (check (hash-get rep "pull_status") => 200)
                  (check (hash-get rep "push_status") => 200)
                  (let ((pull-r (hash-get rep "pull_report"))
                        (push-r (hash-get rep "push_report")))
                    (check (hash-get pull-r "capsules_synced") => 1)
                    (check (hash-get pull-r "unverified_bits_ignored") => 0)
                    (check (hash-get pull-r "dst_admitted_count") => 2)
                    (check (hash-get push-r "capsules_synced") => 1)
                    (check (hash-get push-r "unverified_bits_ignored") => 0)
                    (check (hash-get push-r "bitsets_converged") => #t)
                    (check (hash-get push-r "dst_admitted_count") => 2)))

                ;; Both nodes' isolated L0 pools are now warm strictly via TCP wire gossip!
                (check (probe-server-thought-graph-l0-warm? reqA plA pool-opt: poolB) => #t)
                (check (probe-server-thought-graph-l0-warm? reqB plB pool-opt: poolA) => #t)

                ;; Remote metrics over TCP confirm zero Byzantine rejections and converged joins.
                (let-values (((mc mh _) (byzantine-gossip-peer-remote-metrics "127.0.0.1" portB)))
                  (check mc => 200)
                  (check (hash-get mh "ok") => #t)
                  (check (>= (hash-get mh "crdt_sync_joins") 1) => #t)))))
          (begin
            (stop-byzantine-gossip-peer-listener! lstA)
            (stop-byzantine-gossip-peer-listener! lstB)))))

    (test-case "2. Red-Team over-the-wire phantom bitset, Sybil drift & CRC32C tamper defense"
      (reset-byzantine-gossip-wire-serving!)
      (let* ((spec  (%make-tcp-test-spec))
             (poolB (create-thought-fwht-shared-capsule-pool 64 1 1))
             (nodeB (create-byzantine-capsule-mesh-node
                      "metal-defense-node" (list spec)
                      silicon-profile: 'apple-metal-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: 1))
             (lstB  (start-byzantine-gossip-peer-listener! node-opt: nodeB pool-opt: poolB port: 0))
             (portB (byzantine-gossip-peer-listener-port lstB)))
        (unwind-protect
          (begin
            (byzantine-gossip-peer-remote-frame! "127.0.0.1" portB fg-slice-us: 1200)

            ;; Attack A: Forged phantom bitset over real TCP (`word 0, bits = 7` -> 3 fake bits, 0 capsules).
            (let* ((forged-words (list (hash ("word" 0) ("bits" 7))))
                   (payload (tl-to-json (hash ("wire_version" 1)
                                              ("node_id" "sybil-phantom-peer")
                                              ("bitset_words" forged-words)
                                              ("envelopes" '())))))
              (let-values (((c h _)
                            (byzantine-gossip-http-exchange
                              "127.0.0.1" portB "POST" "/v1/emmu/gossip/sync"
                              body: payload)))
                (check c => 200)
                (check (hash-get h "capsules_synced") => 0)
                (check (hash-get h "unverified_bits_ignored") => 3)
                (check (hash-get h "bitsets_converged") => #f)
                (check (hash-get h "dst_admitted_count") => 0)))

            ;; Attack B: 99,999 Sybil votes with excessive logit drift (`18500` vs `18400`) -> 422 rejected.
            (let* ((cap (%export-tcp-capsule spec (%make-tcp-test-source) "Sybil-Drift-Node" 48 1))
                   (env (pack-byzantine-capsule-gossip-envelope
                          cap
                          sender-id: "sybil-drift-peer"
                          req-cap: #b0011
                          revocation-epoch: 1
                          peer-votes: 99999
                          verify-cost-us: 20
                          feature-tokens: '(sybil-drift)
                          footprint-mask: #b0001
                          claimed-logit-milli: 18400)))
              (let-values (((c h _)
                            (byzantine-gossip-peer-push-envelope!
                              "127.0.0.1" portB env
                              local-logit-milli: 18500 local-lineage-epoch: 1)))
                (check c => 422)
                (check (hash-get h "admitted") => #f))

              ;; Attack C: Tampered CRC32C checksum over real TCP -> 400 rejected.
              (let* ((wht (byzantine-gossip-envelope->wire-hash env)))
                (hash-put! wht "frame_crc32c" (fx+ (hash-get wht "frame_crc32c") 1))
                (let-values (((c h _)
                              (byzantine-gossip-http-exchange
                                "127.0.0.1" portB "POST" "/v1/emmu/gossip/admit"
                                body: (tl-to-json (hash ("tenant_domain" 1) ("envelope" wht))))))
                  (check c => 400)
                  (check (hash-get h "ok") => #f))))

            ;; Attack D: Unknown route over real TCP -> fail-closed 404.
            (let-values (((c h _)
                          (byzantine-gossip-http-exchange
                            "127.0.0.1" portB "GET" "/v1/emmu/gossip/unknown-admin")))
              (check c => 404)
              (check (hash-get h "ok") => #f)))
          (stop-byzantine-gossip-peer-listener! lstB))))

    (test-case "3. Real TCP coupled revocation fence, fail-closed closed port & zero-mutex hygiene"
      (reset-byzantine-gossip-wire-serving!)
      (let* ((spec  (%make-tcp-test-spec))
             (poolB (create-thought-fwht-shared-capsule-pool 64 1 1))
             (nodeB (create-byzantine-capsule-mesh-node
                      "metal-revoke-node" (list spec)
                      silicon-profile: 'apple-metal-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: 1))
             (lstB  (start-byzantine-gossip-peer-listener! node-opt: nodeB pool-opt: poolB port: 0))
             (portB (byzantine-gossip-peer-listener-port lstB)))
        (unwind-protect
          (begin
            (byzantine-gossip-peer-remote-frame! "127.0.0.1" portB fg-slice-us: 1200)
            (let* ((cap1 (%export-tcp-capsule spec (%make-tcp-test-source) "Epoch1-Node" 48 1))
                   (env1 (pack-byzantine-capsule-gossip-envelope
                           cap1
                           sender-id: "epoch1-peer"
                           req-cap: #b0011
                           revocation-epoch: 1
                           peer-votes: 10
                           verify-cost-us: 20
                           feature-tokens: '(epoch1-lemma)
                           footprint-mask: #b0001
                           claimed-logit-milli: 18400)))
              (let-values (((c1 _h1 _r1) (byzantine-gossip-peer-push-envelope!
                                       "127.0.0.1" portB env1
                                       local-logit-milli: 18400 local-lineage-epoch: 1)))
                (check c1 => 200))

              ;; Trigger coupled revocation epoch bump over real TCP (`1 -> 2`).
              (let-values (((rc rh _) (byzantine-gossip-peer-remote-revoke!
                                        "127.0.0.1" portB dirty-cone-mask: #b0001)))
                (check rc => 200)
                (check (hash-get rh "ok") => #t)
                (check (hash-get rh "new_epoch") => 2))

              ;; Replaying epoch-1 capsule over real TCP is now rejected (`403` stale epoch).
              (let-values (((c2 h2 _) (byzantine-gossip-peer-push-envelope!
                                        "127.0.0.1" portB env1
                                        local-logit-milli: 18400 local-lineage-epoch: 2)))
                (check c2 => 403)
                (check (hash-get h2 "admitted") => #f)
                (check (hash-get h2 "status") => "stale-revocation-epoch"))))
          (stop-byzantine-gossip-peer-listener! lstB))

        ;; After stopping listener, targeting the closed port fails closed with status 0 (no crash).
        (let-values (((c-dead h-dead err-str)
                      (byzantine-gossip-peer-remote-metrics "127.0.0.1" portB timeout-sec: 1.0)))
          (check c-dead => 0)
          (check h-dead => #f)
          (check (and (string? err-str) (> (string-length err-str) 0)) => #t))

        ;; Zero raw OS mutex hygiene check on `byzantine-gossip-peer-client.ss`.
        (let ((src (%read-file-text "server/http-plane/byzantine-gossip-peer-client.ss")))
          (check (%str-contains? src "make-mutex") => #f)
          (check (%str-contains? src "mutex-lock!") => #f)
          (check (%str-contains? src "mutex-unlock!") => #f)))

    (test-case "4. Concurrent multi-thread TCP gossip stress & explicit malformed-JSON error propagation"
      (reset-byzantine-gossip-wire-serving!)
      ;; Part A: 4 concurrent threads hammering 2 live loopback TCP listeners
      ;; (honest cross-silicon push/sync + simultaneous phantom-bitset, CRC32C & Sybil attacks).
      (let* ((spec  (%make-tcp-test-spec))
             (srcA  (%make-tcp-test-source))
             (srcB  (%make-tcp-alt-source))
             (ftA   '(stress-ascend-lemma))
             (ftB   '(stress-metal-lemma))
             (poolA (create-thought-fwht-shared-capsule-pool 64 1 1))
             (poolB (create-thought-fwht-shared-capsule-pool 64 1 1))
             (nodeA (create-byzantine-capsule-mesh-node
                      "stress-ascend-node" (list spec)
                      silicon-profile: 'ascend-davinci-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: 1))
             (nodeB (create-byzantine-capsule-mesh-node
                      "stress-metal-node" (list spec)
                      silicon-profile: 'apple-metal-fp16
                      host-cap-ceiling: #b0111
                      min-rev-epoch: 1))
             (lstA  (start-byzantine-gossip-peer-listener! node-opt: nodeA pool-opt: poolA port: 0))
             (lstB  (start-byzantine-gossip-peer-listener! node-opt: nodeB pool-opt: poolB port: 0))
             (portA (byzantine-gossip-peer-listener-port lstA))
             (portB (byzantine-gossip-peer-listener-port lstB)))
        (unwind-protect
          (begin
            (byzantine-gossip-peer-remote-frame! "127.0.0.1" portA fg-slice-us: 1200)
            (byzantine-gossip-peer-remote-frame! "127.0.0.1" portB fg-slice-us: 1200)
            (let* ((capA (%export-tcp-capsule spec srcA "Stress-Ascend-1" 48 1))
                   (capB (%export-tcp-capsule spec srcB "Stress-Metal-1" 48 1))
                   (envA (pack-byzantine-capsule-gossip-envelope
                           capA
                           sender-id: "stress-ascend-node"
                           req-cap: #b0011
                           revocation-epoch: 1
                           peer-votes: 1
                           verify-cost-us: 20
                           feature-tokens: ftA
                           footprint-mask: #b0001
                           claimed-logit-milli: 18400))
                   (envB (pack-byzantine-capsule-gossip-envelope
                           capB
                           sender-id: "stress-metal-node"
                           req-cap: #b0011
                           revocation-epoch: 1
                           peer-votes: 1
                           verify-cost-us: 20
                           feature-tokens: ftB
                           footprint-mask: #b0010
                           claimed-logit-milli: 18402))
                   (sybil-env (pack-byzantine-capsule-gossip-envelope
                                capA
                                sender-id: "stress-sybil-flood"
                                req-cap: #b0011
                                revocation-epoch: 1
                                peer-votes: 99999
                                verify-cost-us: 20
                                feature-tokens: '(stress-sybil)
                                footprint-mask: #b0001
                                claimed-logit-milli: 18400))
                   (tampered-wht (let ((w (byzantine-gossip-envelope->wire-hash envA)))
                                   (hash-put! w "frame_crc32c" (fx+ (hash-get w "frame_crc32c") 7))
                                   w))
                   (phantom-payload (tl-to-json
                                      (hash ("wire_version" 1)
                                            ("node_id" "stress-phantom-peer")
                                            ("bitset_words" (list (hash ("word" 0) ("bits" 15))))
                                            ("envelopes" '()))))
                   (tamper-payload  (tl-to-json
                                      (hash ("tenant_domain" 1)
                                            ("envelope" tampered-wht))))
                   (t-honestA
                     (spawn
                       (lambda ()
                         (let lp ((i 0) (ok-cnt 0))
                           (if (fx>= i 4)
                             ok-cnt
                             (let-values (((c h _)
                                           (byzantine-gossip-peer-push-envelope!
                                             "127.0.0.1" portA envA
                                             local-logit-milli: 18400 local-lineage-epoch: 1)))
                               (lp (fx+ i 1)
                                   (if (and (fx= c 200) (hash-table? h) (hash-get h "admitted"))
                                     (fx+ ok-cnt 1)
                                     ok-cnt))))))))
                   (t-honestB
                     (spawn
                       (lambda ()
                         (let lp ((i 0) (ok-cnt 0))
                           (if (fx>= i 4)
                             ok-cnt
                             (let-values (((c h _)
                                           (byzantine-gossip-peer-push-envelope!
                                             "127.0.0.1" portB envB
                                             local-logit-milli: 18402 local-lineage-epoch: 1)))
                               (lp (fx+ i 1)
                                   (if (and (fx= c 200) (hash-table? h) (hash-get h "admitted"))
                                     (fx+ ok-cnt 1)
                                     ok-cnt))))))))
                   (t-red-phantom-crc
                     (spawn
                       (lambda ()
                         (let lp ((i 0) (blocked 0))
                           (if (fx>= i 6)
                             blocked
                             (let-values (((c1 h1 _r1)
                                           (byzantine-gossip-http-exchange
                                             "127.0.0.1" portB "POST" "/v1/emmu/gossip/sync"
                                             body: phantom-payload))
                                          ((c2 h2 _r2)
                                           (byzantine-gossip-http-exchange
                                             "127.0.0.1" portB "POST" "/v1/emmu/gossip/admit"
                                             body: tamper-payload)))
                               (lp (fx+ i 1)
                                   (if (and (fx= c1 200) (hash-table? h1)
                                            (fx= (hash-get h1 "capsules_synced") 0)
                                            (fx>= (hash-get h1 "unverified_bits_ignored") 1)
                                            (fx= c2 400) (hash-table? h2)
                                            (eq? (hash-get h2 "ok") #f))
                                     (fx+ blocked 1)
                                     blocked))))))))
                   (t-red-sybil
                     (spawn
                       (lambda ()
                         (let lp ((i 0) (rejected 0))
                           (if (fx>= i 6)
                             rejected
                             (let-values (((c h _)
                                           (byzantine-gossip-peer-push-envelope!
                                             "127.0.0.1" portA sybil-env
                                             local-logit-milli: 18520 local-lineage-epoch: 1)))
                               (lp (fx+ i 1)
                                   (if (and (fx= c 422) (hash-table? h)
                                            (eq? (hash-get h "admitted") #f))
                                     (fx+ rejected 1)
                                     rejected))))))))
                   (res-hA (thread-join! t-honestA))
                   (res-hB (thread-join! t-honestB))
                   (res-rp (thread-join! t-red-phantom-crc))
                   (res-rs (thread-join! t-red-sybil)))
              (check res-hA => 4)
              (check res-hB => 4)
              (check res-rp => 6)
              (check res-rs => 6)

              ;; Final bidirectional convergence over TCP after concurrent storm.
              (let-values (((ok? rep)
                            (byzantine-gossip-peer-bidirectional-sync!
                              "127.0.0.1" portB
                              node-opt: nodeA
                              pool-opt: poolA
                              local-logit-milli: 18401
                              local-lineage-epoch: 1)))
                (check ok? => #t)
                (check (hash-get (hash-get rep "pull_report") "dst_admitted_count") => 2)
                (check (hash-get (hash-get rep "push_report") "dst_admitted_count") => 2)
                (check (hash-get (hash-get rep "push_report") "bitsets_converged") => #t))

              ;; Both isolated L0 pools warmed with exact honest capsules & zero poisoning.
              (let-values (((reqA plA) (%make-tcp-l0-probe spec srcA ftA 1))
                           ((reqB plB) (%make-tcp-l0-probe spec srcB ftB 1)))
                (check (probe-server-thought-graph-l0-warm? reqA plA pool-opt: poolB) => #t)
                (check (probe-server-thought-graph-l0-warm? reqB plB pool-opt: poolA) => #t))))
          (begin
            (stop-byzantine-gossip-peer-listener! lstA)
            (stop-byzantine-gossip-peer-listener! lstB)))
        (check (hash-get (byzantine-gossip-peer-listener-stats lstA) "active_conns") => 0)
        (check (hash-get (byzantine-gossip-peer-listener-stats lstB) "active_conns") => 0))

      ;; Part B: Explicit malformed-JSON error propagation on HTTP 200 (zero silent swallow).
      (let* ((bad-sh (start-byte-framed-loopback-server!
                       (lambda (_m _p _b)
                         (values "200 OK" "{malformed-json-body"))
                       0))
             (bad-port (vector-ref bad-sh 1)))
        (unwind-protect
          (let-values (((c parsed detail)
                        (byzantine-gossip-http-exchange
                          "127.0.0.1" bad-port "GET" "/v1/emmu/gossip/state")))
            (check c => 200)
            (check parsed => #f)
            (check (%str-contains? detail "invalid-json-response:") => #t))
          (stop-byte-framed-loopback-server! bad-sh)))))))
