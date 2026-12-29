;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP/TCP REST Control-Plane Adapter & Loopback Server
;;; (`server/http-plane/features/microkernel-gateway/rest.ss`).
;;; Core multi-tenant PEFT control plane (`DeltaStrataControlPlaneProto.`,
;;; `make-delta-strata-control-plane`) lives in
;;; `Runtime.residency` `(residency +delta-strata-control)`.

(import :std/encoding/json
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/wire/http-framing :std/sync/atomic)

(export +max-rest-header-bytes+
        +max-rest-body-bytes+
        +default-rest-read-timeout-sec+
        +default-rest-max-conns+
        loopback-server-stats
        dispatch-delta-strata-route
        start-delta-strata-loopback-server!
        stop-delta-strata-loopback-server!
        delta-strata-rest-fault-count
        reset-delta-strata-rest-fault-count!
        delta-strata-route-known?
        delta-strata-route-count
        delta-strata-rest-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def *delta-strata-rest-fault-count* (make-atomic-fxbox 0))
(def (delta-strata-rest-fault-count) => :fixnum
  (atomic-fxbox-ref *delta-strata-rest-fault-count* (memory-order acquire)))
(def (reset-delta-strata-rest-fault-count!) => :void
  (atomic-fxbox-set! *delta-strata-rest-fault-count* 0 (memory-order release))
  (void))
(def (%delta-strata-rest-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *delta-strata-rest-fault-count* 1 (memory-order relaxed))
  #f)

(def %rest-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%to-json-string obj) => :string
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

;; Load-time immutable pre-interned error JSON LUT: zero heap allocation on hot rejection paths.
(def +rest-static-err-json+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (sym)
        (hash-put! ht sym
          (string-append "{\"ok\":false,\"error\":\"" (symbol->string sym) "\"}")))
      '(route-not-found invalid-json body-too-large
        missing-required-fields missing-path missing-gpu-fence-epoch))
    ht))

(def (%parse-json-body (body : :string))
  (with-catch %delta-strata-rest-record-fault-false!
    (lambda ()
      (let ((obj (read-json (open-input-string body) %rest-json-opts)))
        (and (hash-table? obj) obj)))))

(def (%err-resp (code : :fixnum) rsn)
  (let ((pre (and (symbol? rsn) (hash-ref +rest-static-err-json+ rsn #f))))
    (values code "application/json"
            (or pre
                (%to-json-string (hash ("ok" #f)
                                       ("error" (if (symbol? rsn) (symbol->string rsn) rsn))))))))

(def (%ok-resp (code : :fixnum) payload)
  (let ((out (hash-copy payload)))
    (hash-put! out "ok" #t)
    (values code "application/json" (%to-json-string out))))

(def (%req-nonempty-string j (key : :string))
  (let ((v (rc-opt-string j key 'invalid)))
    (if (and (string? v) (fx> (string-length v) 0)) v 'invalid)))

(def (%opt-nonempty-string j (key : :string) (default : :string))
  (let ((v (rc-opt-string j key default)))
    (if (and (string? v) (fx> (string-length v) 0)) v 'invalid)))

(def (%handle-list-bundles cp _body)
  (%ok-resp 200 (.call cp .list-bundles)))

(def (%handle-metrics cp _body)
  (values 200 "text/plain; version=0.0.4" (.call cp .prometheus-text)))

(def (%handle-load cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((dir  (%req-nonempty-string j "path"))
            (bid  (%req-nonempty-string j "bundle_id"))
            (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
            (lcap (rc-opt-exact-int j "per_layer_norm_cap_bps" #f 0 +rc-max-u32+))
            (rdef (%opt-nonempty-string j "role_default" "task-skill")))
        (if (rc-any-invalid? (list dir bid dtag lcap rdef))
          (%err-resp 400 'missing-required-fields)
          (let-values (((ok? code res)
                        (.call cp .load-package! dir (string->symbol bid) dtag
                               per-layer-norm-cap-bps: lcap
                               role-default: (string->symbol rdef))))
            (if ok? (%ok-resp code res) (%err-resp code res))))))))

(def (%handle-swap cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((obid (%req-nonempty-string j "old_bundle_id"))
            (ndir (%req-nonempty-string j "new_path"))
            (nbid (%req-nonempty-string j "new_bundle_id"))
            (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
            (ep   (rc-opt-exact-int j "epoch" #f 0 +rc-max-ts-ms+))
            (lcap (rc-opt-exact-int j "per_layer_norm_cap_bps" #f 0 +rc-max-u32+)))
        (if (rc-any-invalid? (list obid ndir nbid dtag ep lcap))
          (%err-resp 400 'missing-required-fields)
          (let-values (((ok? code res)
                        (.call cp .swap-package! (string->symbol obid) ndir (string->symbol nbid) dtag
                               epoch: ep
                               per-layer-norm-cap-bps: lcap)))
            (if ok? (%ok-resp code res) (%err-resp code res))))))))

(def (%handle-reclaim cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((ge (rc-opt-exact-int j "gpu_fence_epoch" 'invalid 0 +rc-max-ts-ms+)))
        (if (eq? ge 'invalid)
          (%err-resp 400 'missing-gpu-fence-epoch)
          (let-values (((ok? code res) (.call cp .reclaim! ge)))
            (if ok? (%ok-resp code res) (%err-resp code res))))))))

(def (%handle-seal cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((bid  (%req-nonempty-string j "bundle_id"))
            (dir  (%req-nonempty-string j "path"))
            (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+)))
        (if (rc-any-invalid? (list bid dir dtag))
          (%err-resp 400 'missing-required-fields)
          (let-values (((ok? code res)
                        (.call cp .seal-bundle! (string->symbol bid) dir dtag)))
            (if ok? (%ok-resp code res) (%err-resp code res))))))))

(def (%handle-verify-seal cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((dir (%req-nonempty-string j "path")))
        (if (eq? dir 'invalid)
          (%err-resp 400 'missing-path)
          (let-values (((ok? code res) (.call cp .verify-seal dir)))
            (if ok? (%ok-resp code res) (%err-resp code res))))))))

(def (%handle-resolve cp (body : :string))
  (let ((j (%parse-json-body body)))
    (if (not (hash-table? j))
      (%err-resp 400 'invalid-json)
      (let ((mdl  (%req-nonempty-string j "model"))
            (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
            (lyr  (rc-opt-exact-int j "layer" 'invalid -1 +rc-max-u32+))
            (tmod (%req-nonempty-string j "target_module")))
        (if (rc-any-invalid? (list mdl dtag lyr tmod))
          (%err-resp 400 'missing-required-fields)
          (let-values (((ok? code base-or-rsn dids)
                        (.call cp .resolve-model-deltas mdl dtag lyr (string->symbol tmod))))
            (if ok?
              (%ok-resp code (hash ("base_model" base-or-rsn)
                                   ("delta_ids"  (map symbol->string dids))))
              (%err-resp code base-or-rsn))))))))

;; Load-time immutable O(1) route dispatch tables (2 GET + 6 POST = 8 sealed routes).
(def +delta-strata-get-routes+
  (let ((ht (make-hash-table)))
    (hash-put! ht "/v1/adapters" %handle-list-bundles)
    (hash-put! ht "/v1/adapters/metrics" %handle-metrics)
    ht))

(def +delta-strata-post-routes+
  (let ((ht (make-hash-table)))
    (hash-put! ht "/v1/adapters/load" %handle-load)
    (hash-put! ht "/v1/adapters/swap" %handle-swap)
    (hash-put! ht "/v1/adapters/reclaim" %handle-reclaim)
    (hash-put! ht "/v1/adapters/seal" %handle-seal)
    (hash-put! ht "/v1/adapters/verify-seal" %handle-verify-seal)
    (hash-put! ht "/v1/adapters/resolve" %handle-resolve)
    ht))

(def (delta-strata-route-count) => :fixnum
  (fx+ (hash-length +delta-strata-get-routes+)
       (hash-length +delta-strata-post-routes+)))

(def (delta-strata-route-known? (method : :string) (path : :string)) => :boolean
  (let ((tbl (cond
               ((string=? method "GET")  +delta-strata-get-routes+)
               ((string=? method "POST") +delta-strata-post-routes+)
               (else #f))))
    (if (and tbl (hash-ref tbl path #f)) #t #f)))

(def (delta-strata-rest-sealed?) => :boolean
  (and (fx= (delta-strata-route-count) 8)
       (fx= (hash-length +rest-static-err-json+) 6)
       (delta-strata-route-known? "GET" "/v1/adapters")
       (delta-strata-route-known? "POST" "/v1/adapters/resolve")))

;; Framework-agnostic REST dispatcher for `/v1/adapters/*`.
;; Returns `(values status-code content-type body-string)`.
(def (dispatch-delta-strata-route cp (method : :string) (path : :string) (body : :string := ""))
  (if (fx> (string-length body) +max-rest-body-bytes+)
    (%err-resp 413 'body-too-large)
    (let ((handler (cond
                     ((string=? method "GET")  (hash-ref +delta-strata-get-routes+ path #f))
                     ((string=? method "POST") (hash-ref +delta-strata-post-routes+ path #f))
                     (else #f))))
      (if handler
        (handler cp body)
        (%err-resp 404 'route-not-found)))))

;; Launch ephemeral `127.0.0.1:0` HTTP/1.1 loopback control-plane server.
;; Delegates byte framing, UTF-8 decoding, `408` slowloris deadline, `413` cap,
;; `400` truncation check, and `503` active-connection semaphore to
;; `server/wire/http-framing.ss`.
;; Optional `extra-router`: `(lambda (method path body) -> (values code ctype body) | #f)`.
(def (start-delta-strata-loopback-server! cp (port : :fixnum := 0)
                                          max-body-bytes: (max-body +max-rest-body-bytes+)
                                          read-timeout-sec: (rtimeout +default-rest-read-timeout-sec+)
                                          max-conns: (max-conns +default-rest-max-conns+)
                                          extra-router: (extra-router #f))
  (unless (and (fx>= port 0) (fx<= port +rc-max-port+))
    (error "start-delta-strata-loopback-server!: invalid port" port))
  (unless (and (fixnum? max-body) (fx> max-body 0))
    (error "start-delta-strata-loopback-server!: max-body-bytes must be positive" max-body))
  (unless (and (real? rtimeout) (finite? rtimeout) (> rtimeout 0))
    (error "start-delta-strata-loopback-server!: read-timeout-sec must be positive finite" rtimeout))
  (unless (and (fixnum? max-conns) (fx> max-conns 0))
    (error "start-delta-strata-loopback-server!: max-conns must be positive" max-conns))
  (unless (or (not extra-router) (procedure? extra-router))
    (error "start-delta-strata-loopback-server!: extra-router must be procedure or #f" extra-router))
  (start-byte-framed-loopback-server!
    (lambda (method target body)
      (let ((ext (and extra-router
                      (call-with-values
                        (lambda () (extra-router method target body))
                        (lambda vals
                          (if (and (= (length vals) 3) (integer? (car vals)))
                            vals
                            #f))))))
        (if ext
          (values (car ext) (cadr ext) (caddr ext))
          (dispatch-delta-strata-route cp method target body))))
    port
    max-body-bytes: max-body
    read-timeout-sec: rtimeout
    max-conns: max-conns))

(def (stop-delta-strata-loopback-server! handle)
  (stop-byte-framed-loopback-server! handle))
