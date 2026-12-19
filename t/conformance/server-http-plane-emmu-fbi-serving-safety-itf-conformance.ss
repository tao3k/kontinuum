;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/emmu-federated-bloom-serving.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json string->json make-JSONReadOptions)
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/server/http-plane/emmu-federated-bloom-serving)

(include "conformance-funflow-runner.ss")

(def (%decode-json-ht s)
  (string->json s (make-JSONReadOptions key-as-symbol: #f object-as-hash: #t)))

(def %p8-shared-serving-mesh
  (let ((m (make-federated-bloom-inventory-mesh "srv-p8-node" cluster-id: "srv-p8-cl")))
    (federated-bloom-mesh-register-local-prefix! m 7 33 44 hit-delta: 2)
    m))

(.def (ServerHttpPlaneEmmuFbiServingSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-http-plane-emmu-fbi-serving-safety"
  source-path:          "server/http-plane/emmu-federated-bloom-serving.ss"
  boundary-probe-id:    "server-http-plane-emmu-fbi-serving-safety:bounds"
  concurrency-probe-id: "server-http-plane-emmu-fbi-serving-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & closed 4-route O(1) LUT
    (cf-assert-true!  "sealed"    (emmu-federated-bloom-serving-sealed?))
    (cf-assert-true!  "facade"    (object? EmmuFederatedBloomServingContract.))
    (cf-assert-eq!    "route-cnt" (.@ EmmuFederatedBloomServingContract. route-count) 4)
    (cf-assert-true!  "r-tel"     (fbi-route-admitted? "GET"  "/v1/protocols/inventory/telemetry"))
    (cf-assert-true!  "r-gos"     (fbi-route-admitted? "POST" "/v1/protocols/inventory/gossip"))
    (cf-assert-true!  "r-dis"     (fbi-route-admitted? "POST" "/v1/protocols/inventory/discover-peers"))
    (cf-assert-true!  "r-pre"     (fbi-route-admitted? "POST" "/v1/protocols/inventory/prewarm"))
    (cf-assert-false! "r-badm"    (fbi-route-admitted? "POST" "/v1/protocols/inventory/telemetry"))
    (cf-assert-false! "r-badp"    (fbi-route-admitted? "GET"  "/v1/protocols/inventory/evil"))
    (cf-assert-false! "r-nons"    (fbi-route-admitted? #f     "/v1/protocols/inventory/telemetry"))

    ;; 2. Reset + 404 short-circuit before singleton init + non-string body fail-closed
    (reset-emmu-federated-bloom-serving!)
    (let-values (((st ct body) (dispatch-emmu-federated-bloom-route "GET" "/v1/protocols/inventory/unknown" "")))
      (let ((h (%decode-json-ht body)))
        (cf-assert-eq!    "404-st"  st 404)
        (cf-assert-true!  "404-ct"  (string=? ct "application/json"))
        (cf-assert-false! "404-ok"  (hash-get h "ok"))))

    (let ((mesh (make-federated-bloom-inventory-mesh "srv-node-1" cluster-id: "srv-cl-1"))
          (fw-q (lambda (td) (= td 99))))
      ;; Non-string bodies rejected 400 across all 3 POST endpoints
      (for-each
        (lambda (p)
          (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route "POST" p #f mesh: mesh)))
            (cf-assert-eq! "non-str-400" st 400)
            (cf-assert-false! "non-str-ok" (hash-get (%decode-json-ht body) "ok"))))
        '("/v1/protocols/inventory/gossip"
          "/v1/protocols/inventory/discover-peers"
          "/v1/protocols/inventory/prewarm"))

      ;; 3. Telemetry route
      (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route "GET" "/v1/protocols/inventory/telemetry" "" mesh: mesh)))
        (let ((h (%decode-json-ht body)))
          (cf-assert-eq!   "tel-st" st 200)
          (cf-assert-true! "tel-ok" (hash-get h "ok"))
          (cf-assert-true! "tel-pid" (string=? (hash-get h "protocol_id") "kontinuum-emmu-federated-bloom-v1"))
          (cf-assert-eq!   "tel-c0"  (hash-get h "new_c_files") 0)
          (cf-assert-eq!   "tel-pb0" (hash-get h "policy_bits") 0)))

      ;; 4. Gossip route: quarantined 403, zero-tenant broadcast 403, bad-port broadcast 200 (0 delivered), signed ingest 200, stale 409
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/gossip"
                                  "{\"tenant_domain\":99}" mesh: mesh firewall-quarantined?-fn: fw-q)))
        (cf-assert-eq! "gos-quar" st 403))
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/gossip"
                                  "{\"tenant_domain\":0,\"broadcast_peers\":[{\"node_id\":\"p1\",\"port\":0}]}" mesh: mesh)))
        (cf-assert-eq! "gos-bcast-td0" st 403))
      (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route
                                    "POST" "/v1/protocols/inventory/gossip"
                                    "{\"tenant_domain\":7,\"broadcast_peers\":[{\"node_id\":\"p1\",\"port\":0}]}" mesh: mesh)))
        (let* ((h (%decode-json-ht body))
               (dels (hash-get h "deliveries")))
          (cf-assert-eq! "gos-bcast-st"  st 200)
          (cf-assert-eq! "gos-bcast-del" (hash-get h "delivered_count") 0)
          (cf-assert-eq! "gos-bcast-tot" (hash-get h "total_targets") 1)
          (cf-assert-eq! "gos-bcast-p0-400" (hash-get (car dels) "http_status") 400)))
      (let* ((bh (emmu-bloom-insert-prefix (emmu-bloom-empty-hex) 101 202))
             (sh (compute-emmu-gossip-seal "srv-cl-1" "peer-a" 7 1 1 30000 1000 bh))
             (payload (string-append
                        "{\"tenant_domain\":7,\"source_node_id\":\"peer-a\","
                        "\"inventory_epoch\":1,\"prefix_count\":1,\"ttl_ms\":30000,"
                        "\"sent_ms\":1000,\"now_ms\":1050,\"free_kv_blocks\":200,"
                        "\"bloom_hex\":\"" bh "\",\"seal_hex\":\"" sh "\"}")))
        (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route
                                      "POST" "/v1/protocols/inventory/gossip" payload mesh: mesh)))
          (let ((h (%decode-json-ht body)))
            (cf-assert-eq!   "gos-ing-st"  st 200)
            (cf-assert-true! "gos-ing-adm" (hash-get h "admitted"))
            (cf-assert-true! "gos-ing-sig" (hash-get h "seal_verified"))
            (cf-assert-eq!   "gos-ing-pc"  (hash-get h "peer_count") 1)))
        (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                    "POST" "/v1/protocols/inventory/gossip" payload mesh: mesh)))
          (cf-assert-eq! "gos-stale-409" st 409)))

      ;; 5. Discover-peers route: zero-tenant 403, quarantined 403, invalid params 400, valid hit 200
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/discover-peers"
                                  "{\"tenant_domain\":0,\"hash_hi\":101,\"hash_lo\":202}" mesh: mesh)))
        (cf-assert-eq! "dis-td0" st 403))
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/discover-peers"
                                  "{\"tenant_domain\":99,\"hash_hi\":101,\"hash_lo\":202}" mesh: mesh firewall-quarantined?-fn: fw-q)))
        (cf-assert-eq! "dis-quar" st 403))
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/discover-peers"
                                  "{\"tenant_domain\":7,\"hash_hi\":-1,\"hash_lo\":202}" mesh: mesh)))
        (cf-assert-eq! "dis-bad" st 400))
      (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route
                                    "POST" "/v1/protocols/inventory/discover-peers"
                                    "{\"tenant_domain\":7,\"hash_hi\":101,\"hash_lo\":202}" mesh: mesh)))
        (let ((h (%decode-json-ht body)))
          (cf-assert-eq! "dis-st"   st 200)
          (cf-assert-eq! "dis-hits" (hash-get h "matched_peer_count") 1)
          (cf-assert-eq! "dis-tot"  (hash-get h "total_tenant_peers") 1)))

      ;; 6. Prewarm route: quarantined 403, invalid params 400, commit_local 200
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/prewarm"
                                  "{\"tenant_domain\":99}" mesh: mesh firewall-quarantined?-fn: fw-q)))
        (cf-assert-eq! "pre-quar" st 403))
      (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                  "POST" "/v1/protocols/inventory/prewarm"
                                  "{\"tenant_domain\":7,\"requested_blocks\":-5}" mesh: mesh)))
        (cf-assert-eq! "pre-bad" st 400))
      (let-values (((st _ct body) (dispatch-emmu-federated-bloom-route
                                    "POST" "/v1/protocols/inventory/prewarm"
                                    "{\"tenant_domain\":7,\"target_node_id\":\"peer-new\",\"hash_hi\":77,\"hash_lo\":88,\"hit_count\":10,\"hot_hit_threshold\":5,\"requested_blocks\":8,\"max_prewarm_blocks\":16,\"target_free_kv_blocks\":128,\"min_reserve_kv_blocks\":32,\"commit_local\":true,\"execute_live\":true,\"target_port\":0}"
                                    mesh: mesh)))
        (let* ((h (%decode-json-ht body))
               (lp (hash-get h "live_prewarm")))
          (cf-assert-eq!   "pre-st"   st 200)
          (cf-assert-true! "pre-adm"  (hash-get h "admitted"))
          (cf-assert-eq!   "pre-blks" (hash-get h "planned_blocks") 8)
          (cf-assert-true! "pre-com"  (hash-get h "committed_locally"))
          (cf-assert-eq!   "pre-ep"   (hash-get h "local_epoch") 1)
          (cf-assert-true! "pre-lp-err" (string=? (hash-get lp "error") "missing-target-port"))))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true! "p8-sealed" (emmu-federated-bloom-serving-sealed?))
    (cf-assert-true! "p8-route"  (fbi-route-admitted? "GET" "/v1/protocols/inventory/telemetry"))
    (let-values (((st _ct _b) (dispatch-emmu-federated-bloom-route
                                "GET" "/v1/protocols/inventory/telemetry" ""
                                mesh: %p8-shared-serving-mesh)))
      (cf-assert-eq! "p8-tel-200" st 200))
    (let-values (((st4 _ct _b) (dispatch-emmu-federated-bloom-route
                                 "GET" "/v1/protocols/inventory/nope" ""
                                 mesh: %p8-shared-serving-mesh)))
      (cf-assert-eq! "p8-404" st4 404)))

  check-state!:
  (lambda (st tag)
    (let ((rcnt  (cf-state-int  st "admittedRoutes"))
          (calls (cf-state-int  st "dispatchedCalls"))
          (hst   (cf-state-int  st "lastHttpStatus"))
          (unad? (cf-state-bool st "unadmittedRouteBypass"))
          (ztb?  (cf-state-bool st "zeroTenantBroadcastBypass"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":rcnt")  rcnt 4)
      (cf-assert-true!  (string-append tag ":calls") (fx>= calls 0))
      (cf-assert-true!  (string-append tag ":hst")   (and (fx>= hst 200) (fx<= hst 503)))
      (cf-assert-false! (string-append tag ":no-unad") unad?)
      (cf-assert-false! (string-append tag ":no-ztb")  ztb?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (emmu-federated-bloom-serving-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerHttpPlaneEmmuFbiServingSafetySpec. args))
