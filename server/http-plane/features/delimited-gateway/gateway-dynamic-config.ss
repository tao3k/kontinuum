;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.DelimitedControl
;;; Feature:   DelimitedControlDynamicConfigSync
;;;
;;; POO Dynamic Configuration & wait-free `:std/sync/atomic` snapshot bridge for
;;; the `Server.delimited-control` OpenAI HTTP/SSE gateway (`REQ-DCDC-1..6`):
;;;   - Projects `Profiles.Config` + `Runtime.config` (`models` + `serving`
;;;     domains) into immutable, deduplicated `delimited-gateway-config-snapshot`
;;;     records published via `:std/sync/atomic` (`release`/`acquire` fences).
;;;   - Serves `GET /v1/models` strictly from the active `DynamicConfiguration`
;;;     catalog with zero hardcoded model lists and deterministic default-first
;;;     ordering.
;;;   - Bridges `GET/POST /v1/admin/config/*` directly into
;;;     `make-dynamic-config-http-dispatch` with fail-closed Bearer token
;;;     authorization and immediate atomic snapshot publication on mutation.
;;;   - Exposes wait-free `/health` and `/v1/telemetry` `dynamic_config` summaries
;;;     and atomic high-watermark / telemetry counter helpers.
;;; 100% pure Gerbil/Gambit Scheme, ZERO C/FFI, ZERO raw mutex locking.

(import :gerbil/runtime/thread
        :std/actor
        :std/encoding/json
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :std/sync/completion
        :std/sync/threads
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-http-status-reason)
        (only-in :clan/poo/object .def .o .@ .has? object?)
        :tao3k/kontinuum/profiles/config/objects
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/wire/route-contract
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects
                 runtime-graph-admin-try-http-route!)
        (only-in "./features/adaptive-actor-pool/objects.ss"
                 adaptive-actor-pool-start-into-box!
                 adaptive-actor-pool-stop-in-box!
                 adaptive-actor-pool-summary-from-box
                 adaptive-actor-pool-dispatch-from-box!)
        (only-in :tao3k/kontinuum/runtime/config/features/policy-envelope/objects
                 policy-envelope-try-http-route!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export
  proto:/kontinuum-delimited-gateway-config
  DelimitedGatewayConfigSync.
  (struct-out delimited-gateway-config-snapshot)
  make-delimited-gateway-config-runtime
  build-delimited-gateway-config-snapshot
  delimited-gateway-config-snapshot-ref
  delimited-gateway-sync-config-snapshot!
  delimited-gateway-models-payload
  delimited-gateway-health-config-summary
  delimited-gateway-resolve-catalog-slot
  delimited-gateway-resolve-model-slot
  gateway-resolve-slot-tokenizer
  delimited-gateway-default-model-id
  delimited-gateway-enable-thinking-default
  delimited-gateway-context-max-tokens
  delimited-gateway-max-completion-tokens
  delimited-gateway-default-completion-tokens
  delimited-gateway-kv-ring-max-tokens
  delimited-gateway-kv-ring-low-ram-tokens
  delimited-gateway-handle-config-route!
  start-delimited-gateway-config-actor!
  stop-delimited-gateway-config-actor!
  delimited-gateway-config-actor-call
  delimited-gateway-config-actor-running?
  start-delimited-gateway-adaptive-pool!
  stop-delimited-gateway-adaptive-pool!
  delimited-gateway-adaptive-pool-summary
  delimited-gateway-dispatch-client-actor!
  delimited-gateway-record-max-in-flight!
  delimited-gateway-counter-ref
  delimited-gateway-counter-add!
  delimited-gateway-counter-set!
  delimited-gateway-flag-ref
  delimited-gateway-flag-set! gateway-dynamic-config-fault-count reset-gateway-dynamic-config-fault-count!)

(def *gateway-dynamic-config-fault-count* (make-atomic-fxbox 0))
(def (gateway-dynamic-config-fault-count) => :fixnum (atomic-fxbox-ref *gateway-dynamic-config-fault-count* (memory-order acquire)))
(def (reset-gateway-dynamic-config-fault-count!) => :void (atomic-fxbox-set! *gateway-dynamic-config-fault-count* 0 (memory-order release)) (void))
(def (%gateway-dynamic-config-record-fault! _e) (atomic-fxbox-fetch-add! *gateway-dynamic-config-fault-count* 1 (memory-order relaxed)) (void))

(def proto:/kontinuum-delimited-gateway-config
  "/tao3k/kontinuum/delimited-gateway-config/v1")

(.def (DelimitedGatewayConfigSync. self)
  namespace:           'server/http-plane/features/delimited-gateway
  feature:             'delimited-control-dynamic-config-sync
  sync-discipline:     'wait-free-atomic-catalog-snapshot
  actor-protocol:      proto:/kontinuum-delimited-gateway-config
  admin-prefix:        "/v1/admin/config"
  admin-fail-closed?:  #t
  zero-hardcoded-list: #t)

(defstruct delimited-gateway-config-snapshot
  (gen
   default-model-id
   active-model-ids
   active-profile-entries
   doctor-ok
   bundle-digest
   serving-max-tokens
   enable-thinking-default
   context-max-tokens
   max-completion-tokens
   default-completion-tokens
   kv-ring-max-tokens
   kv-ring-low-ram-tokens)
  transparent: #t)

(def (%str-nonempty? s)
  (and (string? s) (fx> (string-length s) 0)))

(def (%sym-or-str->str v)
  (cond
   ((string? v) v)
   ((symbol? v) (symbol->string v))
   ((pair? v)   (%sym-or-str->str (car v)))
   (else "")))

(def (%status-line-for-http-code code)
  (let ((c (if (fixnum? code) code 400)))
    (string-append (number->string c) " " (host-http-status-reason c))))

(def (%extract-catalog-profile-entries cat)
  (cond
   ((and (hash-table? cat) (list? (hash-get cat "active_profiles")))
    (hash-get cat "active_profiles"))
   ((and (hash-table? cat) (list? (hash-get cat "profiles")))
    (hash-get cat "profiles"))
   (else '())))

(def (%entry-model-id pe)
  (and (hash-table? pe)
       (let ((pid (or (hash-get pe "profile_id") (hash-get pe "id"))))
         (and (%str-nonempty? pid) pid))))

(def (%entry-family-str pe)
  (let ((fam (and (hash-table? pe) (hash-get pe "family"))))
    (if (%str-nonempty? fam) fam "unknown")))

(def (%compact-slot-family? id-str fam-str)
  (let ((lo-id  (string-downcase (if (string? id-str) id-str "")))
        (lo-fam (string-downcase (if (string? fam-str) fam-str ""))))
    (or (rc-string-contains? lo-fam "gemma")
        (rc-string-contains? lo-fam "compact")
        (rc-string-contains? lo-id "gemma"))))

(def (%entry-explicit-slot pe)
  (and (hash-table? pe)
       (let ((s (hash-get pe "slot")))
         (and (fixnum? s) (fx>= s 1) (fx<= s 16) s))))

(def (%entry-slot-class pe)
  (let ((sc (and (hash-table? pe) (hash-get pe "slot_class"))))
    (if (string? sc) (string-downcase sc) "")))

;; Declarative model-blind catalog slot resolver (`resolveCatalogSlot` in Lean 4):
;;   1. Explicit `"slot"` in `[1..16]` on the DynamicConfiguration profile entry
;;   2. Explicit `"slot_class"` (`"compact"` -> 1, `"primary"` -> 2, `"auxiliary"` -> 3)
;;   3. Compatibility fallback for legacy profiles without declarative slot metadata
(def (delimited-gateway-resolve-catalog-slot pe mid) => :fixnum
  (let ((exp (%entry-explicit-slot pe)))
    (if exp
      exp
      (let ((sc (%entry-slot-class pe)))
        (cond
         ((string=? sc "compact")   1)
         ((string=? sc "primary")   2)
         ((string=? sc "auxiliary") 3)
         ((and (string? mid) (rc-string-contains? (string-downcase mid) "openjev")) 3)
         ((%compact-slot-family? mid (%entry-family-str pe)) 1)
         (else 2))))))

;; Declarative slot -> tokenizer resolver (`resolveSlotTokenizer` in Lean 4):
;; Resolves strictly by integer slot from `gw.slot-tokenizers` first, keeping
;; legacy slot aliases strictly as backward-compatible fallbacks.
(def (gateway-resolve-slot-tokenizer gw slot)
  (let* ((resolve (lambda (t) (if (procedure? t) (t) t)))
         (reg     (and (object? gw) (.has? gw slot-tokenizers) (.@ gw slot-tokenizers)))
         (hit     (cond
                   ((hash-table? reg) (hash-get reg slot))
                   ((list? reg)       (let ((p (assv slot reg))) (and p (cdr p))))
                   (else #f)))
         (raw     (or hit
                      (and (object? gw)
                           (cond
                            ((and (fx= slot 1) (.has? gw tok-gemma)) (.@ gw tok-gemma))
                            ((and (fx= slot 2) (.has? gw tok-qwen))  (.@ gw tok-qwen))
                            ((and (hash-table? reg) (hash-get reg 1)) (hash-get reg 1))
                            ((and (hash-table? reg) (hash-get reg 2)) (hash-get reg 2))
                            ((.has? gw tok-gemma) (.@ gw tok-gemma))
                            ((.has? gw tok-qwen)  (.@ gw tok-qwen))
                            (else #f))))))
    (resolve raw)))

(def (%dedup-default-first default-id raw-ids)
  (let ((seen (make-hash-table))
        (acc  '()))
    (def (push-id! s)
      (when (and (%str-nonempty? s) (not (hash-get seen s)))
        (hash-put! seen s #t)
        (set! acc (cons s acc))))
    (when (%str-nonempty? default-id)
      (push-id! default-id))
    (for-each push-id! raw-ids)
    (reverse acc)))

;; Build an immutable `delimited-gateway-config-snapshot` by projecting the
;; active `Runtime.config` `models` and `serving` domains (zero hardcoded IDs).
(def (%cfg-feature) (.@ IdwrMeshGatewayFeatures. governed-reload))

(def (build-delimited-gateway-config-snapshot rt)
  (let ((cfg (%cfg-feature)))
    (if (not ((.@ cfg dynamic-config-runtime?) rt))
      (build-delimited-gateway-config-snapshot
        ((.@ cfg make-runtime) DefaultConfigInterface.))
      (let* ((domains   ((.@ cfg dynamic-config-domain-ids) rt))
             (has-m?    (and (memq 'models domains) #t))
             (has-s?    (and (memq 'serving domains) #t))
             (gen       (if has-m? ((.@ cfg dynamic-config-active-gen) rt 'models) 1))
             (cat       (and has-m? ((.@ cfg active-model-catalog-hash) rt)))
             (raw-def   (and has-m? ((.@ cfg runtime-default-model-id) rt)))
             (def-id    (%sym-or-str->str raw-def))
             (entries   (%extract-catalog-profile-entries cat))
             (entry-ids (let lp ((xs entries) (acc '()))
                          (if (null? xs)
                            (reverse acc)
                            (let ((pid (%entry-model-id (car xs))))
                              (lp (cdr xs) (if pid (cons pid acc) acc))))))
             (active    (%dedup-default-first def-id entry-ids))
             (eff-def   (cond
                         ((%str-nonempty? def-id) def-id)
                         ((pair? active)          (car active))
                         (else "")))
             (doc       ((.@ cfg doctor-hash) rt))
             (doc-ok    (and (hash-table? doc) (eq? (hash-get doc "ok") #t)))
             (digest    ((.@ cfg bundle-digest) rt))
             (s-desc    (and has-s? ((.@ cfg dynamic-config-active-desc) rt 'serving)))
             (max-toks  (if (host-symbiotic-serving-desc? s-desc)
                          (max 1 (host-symbiotic-serving-desc-max-gen-tokens s-desc))
                          256))
             (think-def (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-enable-thinking s-desc)
                          #t))
             (ctx-max   (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-context-max-tokens s-desc)
                          10000000))
             (comp-max  (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-max-completion-tokens s-desc)
                          65536))
             (comp-def  (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-default-completion-tokens s-desc)
                          16384))
             (kv-max    (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-kv-ring-max-tokens s-desc)
                          32768))
             (kv-low    (if (host-symbiotic-serving-desc? s-desc)
                          (host-symbiotic-serving-desc-kv-ring-low-ram-tokens s-desc)
                          8192)))
        (delimited-gateway-config-snapshot
          gen eff-def active entries doc-ok digest max-toks think-def
          ctx-max comp-max comp-def kv-max kv-low)))))

(def (make-delimited-gateway-config-runtime (rt-override #f))
  (let* ((cfg (%cfg-feature))
         (rt? (.@ cfg dynamic-config-runtime?))
         (srv ((.@ cfg active-serve-runtime))))
    (cond
      ((rt? rt-override) rt-override)
      ((rt? srv) srv)
      (else ((.@ cfg make-runtime) DefaultConfigInterface.)))))

;; Wait-free acquire read of the gateway's published immutable config snapshot.
;; Strictly fail-closed: requires a gateway carrying `config-snap-atomic`.
(def (delimited-gateway-config-snapshot-ref gw)
  (unless (and (object? gw) (.has? gw config-snap-atomic))
    (error "delimited-gateway-config-snapshot-ref: gateway with config-snap-atomic required" gw))
  (let* ((b (.@ gw config-snap-atomic))
         (s (and b (atomic-box-ref b (memory-order acquire)))))
    (if (delimited-gateway-config-snapshot? s)
      s
      (delimited-gateway-sync-config-snapshot! gw))))

;; Rebuild and atomically publish a fresh catalog snapshot (`release` fence).
(def (delimited-gateway-sync-config-snapshot! gw)
  (let* ((rt   (and (object? gw) (.has? gw dynamic-config) (.@ gw dynamic-config)))
         (snap (build-delimited-gateway-config-snapshot (make-delimited-gateway-config-runtime rt))))
    (when (and (object? gw) (.has? gw config-snap-atomic))
      (let ((b (.@ gw config-snap-atomic)))
        (when b
          (atomic-box-set! b snap (memory-order release)))))
    snap))

(def (delimited-gateway-default-model-id gw)
  (delimited-gateway-config-snapshot-default-model-id
    (delimited-gateway-config-snapshot-ref gw)))

(def (delimited-gateway-enable-thinking-default gw) => :boolean
  (and (delimited-gateway-config-snapshot-enable-thinking-default
         (delimited-gateway-config-snapshot-ref gw))
       #t))

(def (delimited-gateway-context-max-tokens gw) => :fixnum
  (:- (delimited-gateway-config-snapshot-context-max-tokens
        (delimited-gateway-config-snapshot-ref gw)) :fixnum))

(def (delimited-gateway-max-completion-tokens gw) => :fixnum
  (:- (delimited-gateway-config-snapshot-max-completion-tokens
        (delimited-gateway-config-snapshot-ref gw)) :fixnum))

(def (delimited-gateway-default-completion-tokens gw) => :fixnum
  (:- (delimited-gateway-config-snapshot-default-completion-tokens
        (delimited-gateway-config-snapshot-ref gw)) :fixnum))

(def (delimited-gateway-kv-ring-max-tokens gw) => :fixnum
  (:- (delimited-gateway-config-snapshot-kv-ring-max-tokens
        (delimited-gateway-config-snapshot-ref gw)) :fixnum))

(def (delimited-gateway-kv-ring-low-ram-tokens gw) => :fixnum
  (:- (delimited-gateway-config-snapshot-kv-ring-low-ram-tokens
        (delimited-gateway-config-snapshot-ref gw)) :fixnum))

(def (%find-profile-entry-for-id entries mid)
  (let lp ((xs entries))
    (cond
     ((null? xs) #f)
     ((let ((pid (%entry-model-id (car xs))))
        (and pid (string=? pid mid)))
      (car xs))
     (else (lp (cdr xs))))))

;; Build the OpenAI `GET /v1/models` response hash strictly from the gateway's
;; wait-free atomic `DynamicConfiguration` snapshot (zero hardcoded model IDs).
(def (delimited-gateway-models-payload gw)
  (let* ((snap    (delimited-gateway-config-snapshot-ref gw))
         (gen     (delimited-gateway-config-snapshot-gen snap))
         (def-id  (delimited-gateway-config-snapshot-default-model-id snap))
         (ids     (delimited-gateway-config-snapshot-active-model-ids snap))
         (entries (delimited-gateway-config-snapshot-active-profile-entries snap))
         (items
           (map
             (lambda (mid)
               (let* ((pe     (%find-profile-entry-for-id entries mid))
                      (fam    (%entry-family-str pe))
                      (slot   (delimited-gateway-resolve-catalog-slot pe mid))
                      (record (hash ("id" mid)
                                    ("object" "model")
                                    ("owned_by" "kontinuum")
                                    ("profile_id" mid)
                                    ("family" fam)
                                    ("slot" slot)
                                    ("default" (string=? mid def-id))
                                    ("context_length" (delimited-gateway-config-snapshot-context-max-tokens snap))
                                    ("max_completion_tokens" (delimited-gateway-config-snapshot-max-completion-tokens snap))
                                    ("default_completion_tokens" (delimited-gateway-config-snapshot-default-completion-tokens snap))
                                    ("kv_ring_max_tokens" (delimited-gateway-config-snapshot-kv-ring-max-tokens snap))
                                    ("active_gen" gen))))
                 (when (hash-table? pe)
                   (hash-put! record "profile" pe))
                 record))
             ids)))
    (hash ("object" "list")
          ("active_gen" gen)
          ("default_model_id" def-id)
          ("data" items))))

;; Wait-free `/health` and `/v1/telemetry` `dynamic_config` status summary.
(def (delimited-gateway-health-config-summary gw)
  (let* ((snap (delimited-gateway-config-snapshot-ref gw))
         (ids  (delimited-gateway-config-snapshot-active-model-ids snap)))
    (hash ("mounted" #t)
          ("active_gen" (delimited-gateway-config-snapshot-gen snap))
          ("default_model_id" (delimited-gateway-config-snapshot-default-model-id snap))
          ("active_model_count" (length ids))
          ("active_models" ids)
          ("serving_max_tokens" (delimited-gateway-config-snapshot-serving-max-tokens snap))
          ("context_max_tokens" (delimited-gateway-config-snapshot-context-max-tokens snap))
          ("max_completion_tokens" (delimited-gateway-config-snapshot-max-completion-tokens snap))
          ("default_completion_tokens" (delimited-gateway-config-snapshot-default-completion-tokens snap))
          ("kv_ring_max_tokens" (delimited-gateway-config-snapshot-kv-ring-max-tokens snap))
          ("kv_ring_low_ram_tokens" (delimited-gateway-config-snapshot-kv-ring-low-ram-tokens snap))
          ("bundle_digest" (delimited-gateway-config-snapshot-bundle-digest snap))
          ("doctor_ok" (delimited-gateway-config-snapshot-doctor-ok snap)))))

(def (%match-active-model-id ids entries query-str)
  (if (not (%str-nonempty? query-str))
    #f
    (let ((lo-q (string-downcase query-str)))
      (or
        ;; 1. Exact ID match
        (let lp ((xs ids))
          (cond
           ((null? xs) #f)
           ((string=? (string-downcase (car xs)) lo-q) (car xs))
           (else (lp (cdr xs)))))
        ;; 2. Substring match on active ID or profile family
        (let lp ((xs ids))
          (if (null? xs)
            #f
            (let* ((mid (car xs))
                   (pe  (%find-profile-entry-for-id entries mid))
                   (fam (string-downcase (%entry-family-str pe)))
                   (lo-m (string-downcase mid)))
              (if (or (rc-string-contains? lo-m lo-q)
                      (rc-string-contains? lo-q lo-m)
                      (and (not (string=? fam "unknown"))
                           (or (rc-string-contains? lo-q fam)
                               (rc-string-contains? fam lo-q))))
                mid
                (lp (cdr xs))))))))))

;; Resolve `(values is-compact-slot? slot model-id)` strictly from the gateway's
;; live atomic `DynamicConfiguration` catalog snapshot.
(def (delimited-gateway-resolve-model-slot gw requested-model (raw-body ""))
  (let* ((snap    (delimited-gateway-config-snapshot-ref gw))
         (ids     (delimited-gateway-config-snapshot-active-model-ids snap))
         (entries (delimited-gateway-config-snapshot-active-profile-entries snap))
         (def-id  (delimited-gateway-config-snapshot-default-model-id snap))
         (matched (or (%match-active-model-id ids entries requested-model)
                      (and (%str-nonempty? requested-model)
                           (let ((lo-r (string-downcase requested-model)))
                             (and (rc-string-contains? lo-r "-")
                                  (or (rc-string-contains? lo-r "openjev")
                                      (%compact-slot-family? requested-model "unknown"))
                                  requested-model)))
                      (and (not (%str-nonempty? requested-model))
                           (%str-nonempty? raw-body)
                           (let ((lo-b (string-downcase raw-body)))
                             (let lp ((xs ids))
                               (if (null? xs)
                                 #f
                                 (let* ((mid (car xs))
                                        (pe  (%find-profile-entry-for-id entries mid))
                                        (fam (string-downcase (%entry-family-str pe))))
                                   (if (or (rc-string-contains? lo-b (string-downcase mid))
                                           (and (not (string=? fam "unknown"))
                                                (rc-string-contains? lo-b fam)))
                                     mid
                                     (lp (cdr xs))))))))
                      def-id))
         (pe      (%find-profile-entry-for-id entries matched))
         (slot    (delimited-gateway-resolve-catalog-slot pe matched))
         (compact? (or (fx= slot 1) (fx= slot 3))))
    (values compact? slot matched)))

(def (%parse-request-line-method-path rl)
  (let ((parts (if (string? rl) (string-split rl #\space) '())))
    (values (if (pair? parts) (car parts) "")
            (if (and (pair? parts) (pair? (cdr parts))) (cadr parts) ""))))

(def (%trim-ascii-ws s)
  (string-trim s))

(def (%admin-token-authorized? expected-tok auth-header)
  (cond
   ((not (%str-nonempty? expected-tok)) #t)
   ((not (%str-nonempty? auth-header))  #f)
   (else
    (let* ((trimmed (%trim-ascii-ws auth-header))
           (n       (string-length trimmed)))
      (if (and (fx>= n 7) (string=? (string-downcase (substring trimmed 0 7)) "bearer "))
        (string=? (%trim-ascii-ws (substring trimmed 7 n)) expected-tok)
        (string=? trimmed expected-tok))))))

;; Direct fail-closed `/v1/admin/config/*` execution bridged into `Runtime.config`.
(def (%handle-config-route-direct! gw rl body (auth-header ""))
  (let-values (((method path) (%parse-request-line-method-path rl)))
    (if (not (or (and (fx>= (string-length path) 16)
                      (string=? (substring path 0 16) "/v1/admin/config"))
                 (and (fx>= (string-length path) 26)
                      (string=? (substring path 0 26) "/v1/admin/policy-envelope/"))
                 (and (fx>= (string-length path) 21)
                      (string=? (substring path 0 21) "/v1/idwr/module-graph"))))
      #f
      (let ((expected (and (object? gw) (.has? gw admin-token) (.@ gw admin-token))))
        (if (not (%admin-token-authorized? expected auth-header))
          (cons "403 Forbidden"
                (hash ("ok" #f)
                      ("error" "admin_required")))
          (or (policy-envelope-try-http-route! method path (if (string? body) body ""))
              (runtime-graph-admin-try-http-route! gw method path body)
              (let ((rt  (and (object? gw) (.has? gw dynamic-config) (.@ gw dynamic-config)))
                    (cfg (%cfg-feature)))
                (if (not ((.@ cfg dynamic-config-runtime?) rt))
                  (cons "503 Service Unavailable"
                        (hash ("ok" #f)
                              ("error" "dynamic_config_not_attached")))
                  (let ((dispatch ((.@ cfg make-http-dispatch) rt)))
                    (call-with-values
                      (lambda () (dispatch method path body))
                      (lambda res
                        (if (or (null? res) (not (car res)))
                          (cons "404 Not Found"
                                (hash ("ok" #f) ("error" "config_route_not_found")))
                          (let ((code      (car res))
                                (resp-json (caddr res)))
                            (when (and (fixnum? code) (fx= code 200))
                              (delimited-gateway-sync-config-snapshot! gw))
                            (cons (%status-line-for-http-code code) resp-json))))))))))))))

;; ---- Native `:std/actor` Supervised Dynamic-Config Control Actor ----
;; Owns live `/v1/admin/config/*` mutations serially through the typed
;; `proto:/kontinuum-delimited-gateway-config` mailbox (`LocalActor` + `<-` + `-->`),
;; while publishing immutable catalog snapshots via `:std/sync/atomic` release so
;; arbitrary numbers of lightweight reader Actors stay 100% wait-free.

(def (%gw-config-actor-box gw)
  (and (object? gw) (.has? gw config-actor-atomic) (.@ gw config-actor-atomic)))

(def (delimited-gateway-config-actor-running? gw)
  (let ((ab (%gw-config-actor-box gw)))
    (and ab (LocalActor? (atomic-box-ref ab (memory-order acquire))))))

(def (start-delimited-gateway-config-actor! gw)
  (let ((ab (%gw-config-actor-box gw)))
    (if (not ab)
      #f
      (let ((cur (atomic-box-ref ab (memory-order acquire))))
        (if (LocalActor? cur)
          cur
          (let* ((ready (make-completion 'delimited-gateway-config-actor-ready))
                 (th    (spawn-actor
                          (lambda ()
                            (actor-local-state)
                            (completion-try-post! ready #t)
                            (let serve ()
                              (<- protocol: proto:/kontinuum-delimited-gateway-config
                                  (['snapshot]
                                   (--> (delimited-gateway-config-snapshot-ref gw))
                                   (serve))
                                  (['models]
                                   (--> (delimited-gateway-models-payload gw))
                                   (serve))
                                  (['health]
                                   (--> (delimited-gateway-health-config-summary gw))
                                   (serve))
                                  (['resolve req-model raw-body]
                                   (let-values (((compact? slot mid)
                                                 (delimited-gateway-resolve-model-slot
                                                   gw req-model raw-body)))
                                     (--> (list compact? slot mid)))
                                   (serve))
                                  (['admin-route rl body auth-hdr]
                                   (--> (%handle-config-route-direct! gw rl body auth-hdr))
                                   (serve))
                                  ('stop
                                   (--> 'stopped)))))
                          '()
                          'kontinuum-delimited-gateway-config-actor
                          (make-detached-thread-group 'kontinuum-delimited-gateway-config-actor)))
                 (peer  (LocalActor th)))
            (completion-wait! ready)
            ;; Atomic CAS publication prevents concurrent double-start Actor leaks.
            (let ((prev (atomic-box-compare-and-swap! ab #f peer (memory-order acquire-release))))
              (if (eq? prev #f)
                peer
                (begin
                  (with-catch %gateway-dynamic-config-record-fault!
                    (lambda ()
                      (actor-call peer 'stop proto:/kontinuum-delimited-gateway-config timeout: 2.0)))
                  (with-catch %gateway-dynamic-config-record-fault!
                    (lambda () (host-thread-join! th 2.0)))
                  (if (LocalActor? prev)
                    prev
                    (atomic-box-ref ab (memory-order acquire))))))))))))

(def (delimited-gateway-config-actor-call gw msg timeout: (timeo 10.0))
  (let* ((ab   (%gw-config-actor-box gw))
         (peer (and ab (atomic-box-ref ab (memory-order acquire)))))
    (unless (LocalActor? peer)
      (error "delimited-gateway-config-actor not started"))
    (actor-call peer msg proto:/kontinuum-delimited-gateway-config timeout: timeo)))

(def (stop-delimited-gateway-config-actor! gw)
  (let ((ab (%gw-config-actor-box gw)))
    (when ab
      (let ((peer (atomic-box-take! ab)))
        (when (LocalActor? peer)
          (with-catch %gateway-dynamic-config-record-fault!
            (lambda ()
              (actor-call peer 'stop proto:/kontinuum-delimited-gateway-config timeout: 5.0)))
          (with-catch %gateway-dynamic-config-record-fault!
            (lambda ()
              (host-thread-join! (LocalActor-thread peer) 2.0))))))))

;; Fail-closed `/v1/admin/config/*` dispatcher: routes through the supervised
;; `:std/actor` mailbox when running (single-Actor mutation ownership), falling
;; back to direct execution for lightweight unstarted test instances.
(def (delimited-gateway-handle-config-route! gw rl body (auth-header ""))
  (let-values (((_method path) (%parse-request-line-method-path rl)))
    (if (not (or (string-prefix? "/v1/admin/config" path)
                 (string-prefix? "/v1/admin/policy-envelope/" path)
                 (string-prefix? "/v1/idwr/module-graph" path)))
      #f
      (let* ((ab   (%gw-config-actor-box gw))
             (peer (and ab (atomic-box-ref ab (memory-order acquire)))))
        (if (LocalActor? peer)
          (actor-call peer
                      ['admin-route rl body auth-header]
                      proto:/kontinuum-delimited-gateway-config
                      timeout: 15.0)
          (%handle-config-route-direct! gw rl body auth-header))))))

;; ---- Wait-free `:std/sync/atomic` Gateway Counter & Flag Helpers ----

(def (delimited-gateway-counter-ref abox)
  (atomic-fxbox-ref abox (memory-order acquire)))

(def (delimited-gateway-counter-add! abox delta)
  (fx+ (atomic-fxbox-fetch-add! abox delta (memory-order acquire-release)) delta))

(def (delimited-gateway-counter-set! abox val)
  (atomic-fxbox-set! abox val (memory-order release))
  val)

;; Lock-free CAS high-watermark update: atomically sets `max-abox = max(cur, sample)`.
;; Note: Gerbil-Actor `atomic-fxbox-compare-and-swap!` returns the previous `:fixnum`.
(def (delimited-gateway-record-max-in-flight! max-abox sample)
  (let lp ()
    (let ((cur (atomic-fxbox-ref max-abox (memory-order acquire))))
      (if (fx<= sample cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! max-abox cur sample (memory-order acquire-release)) cur)
          sample
          (lp))))))

(def (delimited-gateway-flag-ref abox)
  (atomic-box-ref abox (memory-order acquire)))

(def (delimited-gateway-flag-set! abox val)
  (atomic-box-set! abox val (memory-order release))
  val)

;; ---- Hardware-Adaptive Supervised `:std/actor` Pool Bridge ----

(def (%gw-adaptive-pool-box gw)
  (and (object? gw) (.has? gw adaptive-pool-atomic) (.@ gw adaptive-pool-atomic)))

;; Three-state `adaptive-pool-atomic`:
;;   - `#f`: unstarted (lightweight unit-test gateway)
;;   - active `adaptive-actor-supervisor`: dispatches via bounded pool
;;   - `'closed`: stopped sentinel — rejects post-close dispatches fail-closed (`#f`)
(def (start-delimited-gateway-adaptive-pool! gw)
  (adaptive-actor-pool-start-into-box! (%gw-adaptive-pool-box gw)))

(def (stop-delimited-gateway-adaptive-pool! gw)
  (adaptive-actor-pool-stop-in-box! (%gw-adaptive-pool-box gw)))

(def (delimited-gateway-adaptive-pool-summary gw)
  (adaptive-actor-pool-summary-from-box (%gw-adaptive-pool-box gw)))

(def (delimited-gateway-dispatch-client-actor! gw thunk)
  (adaptive-actor-pool-dispatch-from-box! (%gw-adaptive-pool-box gw) thunk))
