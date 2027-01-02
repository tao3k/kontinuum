;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; E2E Verification Suite for Unified Multi-GB Delimited-Gateway
;;; `(http-plane +l0-morphism-gateway)` Federation & `AFG-3` Fail-Closed Cascade.

(import :std/test
        :std/encoding/json
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export delimited-gateway-l0-federation-e2e-test)

(def delimited-gateway-l0-federation-e2e-test
  (test-suite "AFG-3: Unified Delimited-Gateway L0 Morphism Federation & Fail-Closed Cascade"

    (test-case "AFG-3: Route precedence & fail-closed bypass on tools, waterfill, opt-out, defeaters, nondet"
      (check (qsm.delimited-gateway-pre-gpu-route #f #t #f #f #t #t #t #t) => 4)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #t #f #t #t #t #t) => 3)
      (check (qsm.delimited-gateway-pre-gpu-route #t #f #f #f #t #t #t #t) => 0)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #t #t #t #t #t) => 0)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #f #f #t #t #t) => 0)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #f #t #f #t #t) => 0)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #f #t #t #t #t) => 1)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #f #t #t #f #t) => 2)
      (check (qsm.delimited-gateway-pre-gpu-route #f #f #f #f #t #t #f #f) => 0))

    (test-case "AFG-3 Live Integration: Delimited-gateway short-circuits Tier-0 & cross-vocab Bucket-1 lemmas with 0 GPU and fences on DRed"
      (let* ((gw   (l0gw.create-l0-morphism-gateway))
             (shm  (string-append "/tmp/kont_test_dg_l0_fed_" (number->string (random-integer 1000000)) ".shm"))
             (sent '())
             (sse-chunks '())
             (sse-done? #f)
             (send-json! (lambda (_c st obj) (set! sent (cons (cons st obj) sent))))
             (send-sse-delta! (lambda (_c _id piece _mid) (set! sse-chunks (cons piece sse-chunks))))
             (send-sse-json! (lambda (_c obj) (set! sse-chunks (cons obj sse-chunks))))
             (send-sse-done! (lambda (_c) (set! sse-done? #t))))
        (unwind-protect
          (begin
            ;; 1. Boot live MAP_SHARED federation peer via BFL-4 and broadcast a cross-vocab Bucket-1 lemma
            (let* ((env-map (hash ("KONTINUUM_FEDERATION_SHM" shm)
                                  ("KONTINUUM_FEDERATION_DID" "did:kontinuum:dg-receiver")
                                  ("KONTINUUM_BUCKET3_CUT_INTERVAL" "8")
                                  ("KONTINUUM_BUCKET3_TAIL_LIMIT" "16")))
                   (rx-peer (l0gw.boot-and-attach-live-federation-peer!
                              env-lookup: (lambda (k) (hash-ref env-map k #f))
                              vocab-digest: 262144
                              recv-margin-fn: (lambda (_p l) (if (string=? l "391") 11866 -5000))
                              gateway: gw))
                   (tx-peer (efed.epistemic-federation-peer-create
                              "did:kontinuum:dg-sender"
                              shm-path: shm
                              vocab-digest: 248320)))
              (check (efed.epistemic-federation-peer? rx-peer) => #t)
              (check (l0gw.l0-morphism-gateway-bucket3-cadence-healthy?) => #t)
              ;; Publish cross-vocab Tier-1 verified lemma ("What is 17 * 23? Answer with just the digits." -> "391")
              (let ((fed-prompt "What is 17 * 23? Answer with just the digits."))
                (check (efed.epistemic-federation-send-bucket1-cartridge!
                         tx-peer
                         (efed.make-epistemic-bucket1-cartridge
                           'universal 'canonical-utf8-ast-proof
                           #x1122334455667788 #xAABBCCDD 248320 1 12
                           #f 0 1 fed-prompt "391" (make-u8vector 0 0)))
                       => #t)
                (efed.epistemic-federation-peer-close! tx-peer)

                ;; 2. Deterministic JSON chat request hits federated Bucket-1 lemma at 0 GPU!
                (let ((req-fed (hash ("model" "gemma4-26b-a4b")
                                     ("temperature" 0.0)
                                     ("messages" (list (hash ("role" "user") ("content" fed-prompt)))))))
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-fed "gemma4-26b-a4b" 0.0 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta!
                           gateway: gw)
                         => #t)
                  (check (pair? sent) => #t)
                  (let* ((resp (cdar sent))
                         (ch   (car (hash-get resp "choices")))
                         (msg  (hash-get ch "message"))
                         (km   (hash-get resp "kontinuum")))
                    (check (hash-get msg "content") => "391")
                    (check (hash-get km "epistemic_short_circuit") => #t)
                    (check (hash-get km "gpu_wave_dispatches") => 0)
                    (check (hash-get km "provenance") => "bucket1-federated-tier1")))

                ;; 3. Streaming SSE request hits cached federated entry cleanly!
                (let ((req-sse (hash ("model" "gemma4-26b-a4b")
                                     ("temperature" 0.0)
                                     ("stream" #t)
                                     ("messages" (list (hash ("role" "user") ("content" fed-prompt)))))))
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-sse "gemma4-26b-a4b" 0.0 #t
                           send-json! send-sse-json! send-sse-done! send-sse-delta!
                           gateway: gw)
                         => #t)
                  (check sse-done? => #t)
                  (check (not (not (member "391" sse-chunks))) => #t))

                ;; 4. Fail-closed AFG-3 bypasses: opt-out, defeaters, temperature > 0, tools
                (let ((req-optout (hash ("model" "gemma4-26b-a4b")
                                        ("epistemic_short_circuit" #f)
                                        ("messages" (list (hash ("role" "user") ("content" fed-prompt))))))
                      (req-defeat (hash ("model" "gemma4-26b-a4b")
                                        ("context_graph" (hash ("defeats" (list "fact-1"))))
                                        ("messages" (list (hash ("role" "user") ("content" fed-prompt))))))
                      (req-temp   (hash ("model" "gemma4-26b-a4b")
                                        ("temperature" 0.7)
                                        ("messages" (list (hash ("role" "user") ("content" fed-prompt))))))
                      (req-tools  (hash ("model" "gemma4-26b-a4b")
                                        ("tools" (list (hash ("type" "function"))))
                                        ("messages" (list (hash ("role" "user") ("content" fed-prompt)))))))
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-optout "gemma4-26b-a4b" 0.0 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta! gateway: gw) => #f)
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-defeat "gemma4-26b-a4b" 0.0 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta! gateway: gw) => #f)
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-temp "gemma4-26b-a4b" 0.7 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta! gateway: gw) => #f)
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-tools "gemma4-26b-a4b" 0.0 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta! gateway: gw) => #f))

                ;; 5. DRed revocation atomically fences the federated lemma -> zero stale bleed!
                (check (l0gw.delimited-gateway-l0-revoke-dred! gw) => 2)
                (let ((req-post-dred (hash ("model" "gemma4-26b-a4b")
                                           ("temperature" 0.0)
                                           ("messages" (list (hash ("role" "user") ("content" fed-prompt)))))))
                  (check (l0gw.try-delimited-gateway-l0-short-circuit!
                           'conn req-post-dred "gemma4-26b-a4b" 0.0 #f
                           send-json! send-sse-json! send-sse-done! send-sse-delta! gateway: gw)
                         => #f))
                (let ((mh (l0gw.l0-morphism-gateway-metrics-hash gw)))
                  (check (hash-get mh "peer_attached") => #t)
                  (check (hash-get mh "federated_promoted") => 1)
                  (check (hash-get mh "federated_hits") => 2)
                  (check (hash-get mh "epoch_fenced") => 1)
                  (check (hash-get mh "bucket3_cadence_healthy") => #t)))))
          (l0gw.detach-and-close-live-federation-peer! gw)
          (when (file-exists? shm) (delete-file shm)))))))
