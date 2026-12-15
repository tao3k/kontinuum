;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP/TCP REST Control-Plane Adapter & Loopback Server
;;; (`server/delta-strata/rest.ss`).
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
        stop-delta-strata-loopback-server! delta-strata-rest-fault-count reset-delta-strata-rest-fault-count!)
(def *delta-strata-rest-fault-count* (make-atomic-fxbox 0)) (def (delta-strata-rest-fault-count) => :fixnum (atomic-fxbox-ref *delta-strata-rest-fault-count* (memory-order acquire))) (def (reset-delta-strata-rest-fault-count!) => :void (atomic-fxbox-set! *delta-strata-rest-fault-count* 0 (memory-order release)) (void)) (def (%delta-strata-rest-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *delta-strata-rest-fault-count* 1 (memory-order relaxed)) #f)

(def %rest-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%to-json-string obj) => :string
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

(def (%parse-json-body (body : :string))
  (with-catch %delta-strata-rest-record-fault-false!
    (lambda ()
      (let ((obj (read-json (open-input-string body) %rest-json-opts)))
        (and (hash-table? obj) obj)))))

(def (%err-resp (code : :fixnum) rsn)
  (values code "application/json"
          (%to-json-string (hash ("ok" #f)
                                 ("error" (if (symbol? rsn) (symbol->string rsn) rsn))))))

(def (%ok-resp (code : :fixnum) payload)
  (let ((out (hash-copy payload)))
    (hash-put! out "ok" #t)
    (values code "application/json" (%to-json-string out))))

;; Framework-agnostic REST dispatcher for `/v1/adapters/*`.
;; Returns `(values status-code content-type body-string)`.
(def (dispatch-delta-strata-route cp (method : :string) (path : :string) (body : :string := ""))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/adapters"))
    (%ok-resp 200 (.call cp .list-bundles)))
   ((and (equal? method "GET") (equal? path "/v1/adapters/metrics"))
    (values 200 "text/plain; version=0.0.4" (.call cp .prometheus-text)))
   ((and (equal? method "POST") (equal? path "/v1/adapters/load"))
    (let ((j (%parse-json-body body)))
      (if (not (hash-table? j))
        (%err-resp 400 'invalid-json)
        (let ((dir  (rc-opt-string j "path" 'invalid))
              (bid  (rc-opt-string j "bundle_id" 'invalid))
              (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
              (lcap (rc-opt-exact-int j "per_layer_norm_cap_bps" #f 0 +rc-max-u32+))
              (rdef (rc-opt-string j "role_default" "task-skill")))
          (if (rc-any-invalid? (list dir bid dtag lcap rdef))
            (%err-resp 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call cp .load-package! dir (string->symbol bid) dtag
                                 per-layer-norm-cap-bps: lcap
                                 role-default: (string->symbol rdef))))
              (if ok? (%ok-resp code res) (%err-resp code res))))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/swap"))
    (let ((j (%parse-json-body body)))
      (if (not (hash-table? j))
        (%err-resp 400 'invalid-json)
        (let ((obid (rc-opt-string j "old_bundle_id" 'invalid))
              (ndir (rc-opt-string j "new_path" 'invalid))
              (nbid (rc-opt-string j "new_bundle_id" 'invalid))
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
   ((and (equal? method "POST") (equal? path "/v1/adapters/reclaim"))
    (let* ((j  (%parse-json-body body))
           (ge (rc-opt-exact-int j "gpu_fence_epoch" 'invalid 0 +rc-max-ts-ms+)))
      (if (eq? ge 'invalid)
        (%err-resp 400 'missing-gpu-fence-epoch)
        (let-values (((ok? code res) (.call cp .reclaim! ge)))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/seal"))
    (let* ((j    (%parse-json-body body))
           (bid  (rc-opt-string j "bundle_id" 'invalid))
           (dir  (rc-opt-string j "path" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+)))
      (if (rc-any-invalid? (list bid dir dtag))
        (%err-resp 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call cp .seal-bundle! (string->symbol bid) dir dtag)))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/verify-seal"))
    (let* ((j   (%parse-json-body body))
           (dir (rc-opt-string j "path" 'invalid)))
      (if (eq? dir 'invalid)
        (%err-resp 400 'missing-path)
        (let-values (((ok? code res) (.call cp .verify-seal dir)))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/resolve"))
    (let* ((j    (%parse-json-body body))
           (mdl  (rc-opt-string j "model" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (lyr  (rc-opt-exact-int j "layer" 'invalid 0 +rc-max-u32+))
           (tmod (rc-opt-string j "target_module" 'invalid)))
      (if (rc-any-invalid? (list mdl dtag lyr tmod))
        (%err-resp 400 'missing-required-fields)
        (let-values (((ok? code base-or-rsn dids)
                      (.call cp .resolve-model-deltas mdl dtag lyr (string->symbol tmod))))
          (if ok?
            (%ok-resp code (hash ("base_model" base-or-rsn)
                                 ("delta_ids"  (map symbol->string dids))))
            (%err-resp code base-or-rsn))))))
   (else
    (%err-resp 404 'route-not-found))))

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
  (start-byte-framed-loopback-server!
    (lambda (method target body)
      (let ((ext (and (procedure? extra-router)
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
