;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin True-SMP HTTP/JSON transport adapter for `Server.http-gateway`
;;; (`/v1/graph-kv/*`). Zero `:clan/poo` or `:gerbil-ascent` dependency so it
;;; links natively into the true-SMP `kontinuum-serve` binary (`just build-server`).
;;;
;;; Enables Marlin's Rust gRPC `SearchGateway` (`marlin.search.v1`) and
;;; `AppServer` (`marlin.app.v1`) to bridge directly to Kontinuum over standard
;;; HTTP/JSON (zero Rust/tonic sidecar inside Kontinuum per ADR-0002).
;;;
;;; Endpoints:
;;;   GET/POST /v1/graph-kv/epoch      -> Shared Org-mode Epoch Cut & Peer CAS
;;;   GET/POST /v1/graph-kv/consult    -> Decoupled Consultation, TTL Coalescer & Anti-LWW Writeback
;;;   POST     /v1/graph-kv/reconcile  -> Lever B Native C11 Arena + Radix Zombie-KV HBM Reclaim

(import :std/net/http/server
        "./http-json.ss"
        "../../compiler/graph-kv-bridge/epoch-core.ss"
        "../../compiler/graph-kv-bridge/c11-custody.ss")

(export (struct-out graph-kv-gateway-config)
        graph-kv-gateway-config-from-env
        make-graph-kv-gateway)

(def (%env-pos-int (name : :string) (fallback : :fixnum))
  => :fixnum
  (let ((raw (getenv name #f)))
    (if (string? raw)
      (let ((n (string->number raw)))
        (if (and (fixnum? n) (fx> n 0)) n fallback))
      fallback)))

(def (%fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%str v (d : :string)) => :string (if (string? v) v d))
(def (%bool v (d : :boolean)) => :boolean (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
(def (%list v) => :list (if (list? v) v '()))

;;; Explicit configuration record for `/v1/graph-kv/*` (zero hardcoded magic literals inside handlers).
(defstruct graph-kv-gateway-config
  ((context-id            : :symbol)
   (hbm-capacity          : :fixnum)
   (slab-bytes            : :fixnum)
   (ttl-ms                : :fixnum)
   (ttl-batch-target      : :fixnum)
   (ttl-max-wait-ms       : :fixnum)
   (ttl-keepalive-lead-ms : :fixnum)
   (external-arena        : :t))
  transparent: #t
  final: #t)

(def (graph-kv-gateway-config-from-env (default-hbm-capacity : :fixnum := 64)
                                       (external-arena #f))
  => graph-kv-gateway-config
  (let* ((ctx-raw (getenv "KONTINUUM_GRAPH_KV_CONTEXT_ID" #f))
         (ctx-id (if (and (string? ctx-raw) (fx> (string-length ctx-raw) 0))
                   (string->symbol ctx-raw)
                   'kontinuum-shared-org)))
    (make-graph-kv-gateway-config
      ctx-id
      (%env-pos-int "KONTINUUM_GRAPH_KV_HBM_CAPACITY" (max 1 default-hbm-capacity))
      (%env-pos-int "KONTINUUM_GRAPH_KV_SLAB_BYTES" 4096)
      (%env-pos-int "KONTINUUM_GRAPH_KV_TTL_MS" 300000)
      (%env-pos-int "KONTINUUM_GRAPH_KV_TTL_BATCH" 3)
      (%env-pos-int "KONTINUUM_GRAPH_KV_TTL_MAX_WAIT_MS" 15000)
      (%env-pos-int "KONTINUUM_GRAPH_KV_TTL_KEEPALIVE_LEAD_MS" 30000)
      external-arena)))

(def (%sym->json-str sym)
  => :string
  (let* ((s (if (symbol? sym) (symbol->string sym) (%str sym "")))
         (n (string-length s))
         (out (make-string n)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%json-str->capability s)
  (cond
    ((not (string? s)) #f)
    ((or (string=? s "structural_local") (string=? s "structural-local")) 'structural-local)
    ((or (string=? s "world_knowledge") (string=? s "world-knowledge")) 'world-knowledge)
    ((or (string=? s "deep_code_audit") (string=? s "deep-code-audit")) 'deep-code-audit)
    ((or (string=? s "adversarial_red_team") (string=? s "adversarial-red-team")) 'adversarial-red-team)
    (else #f)))

(def (%alist->json-hash al)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (p)
        (let ((k (%sym->json-str (car p)))
              (v (cdr p)))
          (hash-put! ht k
            (cond
              ((symbol? v) (%sym->json-str v))
              ((and (list? v) (pair? v) (pair? (car v)) (symbol? (caar v)))
               (%alist->json-hash v))
              ((list? v)
               (map (lambda (x)
                      (cond
                        ((symbol? x) (%sym->json-str x))
                        ((and (list? x) (pair? x) (pair? (car x)) (symbol? (caar x)))
                         (%alist->json-hash x))
                        (else x)))
                    v))
              (else v)))))
      al)
    ht))

(def (%nonempty-str? v)
  => :boolean
  (and (string? v) (fx> (string-length v) 0)))

(def (%valid-fact-key-list? v)
  => :boolean
  (and (list? v)
       (pair? v)
       (let lp ((xs v))
         => :boolean
         (if (null? xs)
           #t
           (if (%nonempty-str? (car xs))
             (lp (cdr xs))
             #f)))))

(def (%with-mutex mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

(def (make-graph-kv-gateway (config : graph-kv-gateway-config := (graph-kv-gateway-config-from-env))
                            (on-live-sessions-invalidated #f))
  (using (cfg config :- graph-kv-gateway-config)
    (let ((coord (create-shared-org-epoch-coordinator cfg.context-id ""))
          (custody (create-c11-kv-custody cfg.hbm-capacity cfg.slab-bytes cfg.external-arena))
          (ttl-coal (create-ttl-escalation-coalescer
                      cfg.ttl-ms cfg.ttl-batch-target cfg.ttl-max-wait-ms cfg.ttl-keepalive-lead-ms))
          ;; Live GPU session reverse-fact index bridged to `scheduler-loop!` via
          ;; single-writer `on-live-sessions-invalidated` callback (`REQ-SINGLE-WRITER-LIVE-RECLAIM`).
          (live-mu (make-mutex 'kont-graph-kv-live-facts))
          (live-session->facts (make-hash-table))
          (live-fact->sessions (make-hash-table)))

      (def (bind-live-session-facts! (sid : :string) (fact-keys : :list))
        (%with-mutex live-mu
          (lambda ()
            (let ((prev (or (hash-get live-session->facts sid) '())))
              (for-each
                (lambda (fk)
                  (unless (member fk prev)
                    (set! prev (cons fk prev)))
                  (let ((sids (or (hash-get live-fact->sessions fk) '())))
                    (unless (member sid sids)
                      (hash-put! live-fact->sessions fk (cons sid sids)))))
                fact-keys)
              (hash-put! live-session->facts sid prev)
              (length prev)))))

      (def (unbind-live-session-unlocked! sid)
        (let ((fks (or (hash-get live-session->facts sid) '())))
          (for-each
            (lambda (fk)
              (let ((rem (let lp ((xs (or (hash-get live-fact->sessions fk) '())) (acc '()))
                           (if (null? xs)
                             (reverse acc)
                             (lp (cdr xs) (if (equal? (car xs) sid) acc (cons (car xs) acc)))))))
                (if (null? rem)
                  (hash-remove! live-fact->sessions fk)
                  (hash-put! live-fact->sessions fk rem))))
            fks)
          (hash-remove! live-session->facts sid)))

      (def (resolve-and-schedule-live-releases! all-keys)
        (let ((affected
               (%with-mutex live-mu
                 (lambda ()
                   (let ((sids '()))
                     (for-each
                       (lambda (raw-k)
                         (let ((fk (if (pair? raw-k) (car raw-k) raw-k)))
                           (for-each
                             (lambda (sid)
                               (unless (member sid sids)
                                 (set! sids (cons sid sids))))
                             (or (hash-get live-fact->sessions fk) '()))))
                       all-keys)
                     (let ((ordered (reverse sids)))
                       (for-each unbind-live-session-unlocked! ordered)
                       ordered))))))
          (when (and on-live-sessions-invalidated (pair? affected))
            (on-live-sessions-invalidated affected))
          affected))

      (def (live-bound-session-count)
        (%with-mutex live-mu (lambda () (hash-length live-session->facts))))

      (values
        ;; 1. GET/POST /v1/graph-kv/epoch
        (lambda ((req : Request) (resp : ResponseHandler))
          (let ((m (Request-method req)))
            (cond
              ((string=? m "GET")
               (let ((ht (%alist->json-hash (coordinator-stats coord)))
                     (cst (%alist->json-hash (c11-custody-stats custody))))
                 (hash-put! cst "live_bound_sessions" (live-bound-session-count))
                 (hash-put! ht "custody" cst)
                 (write-json-response! resp OK ht)))
              ((string=? m "POST")
               (let ((obj (read-request-json req)))
                 (if (not (hash-table? obj))
                   (write-json-response! resp Bad-Request
                     (hash ("error" "expected JSON object")))
                   (let ((act (%str (json-get obj "action") "ingest")))
                     (cond
                       ((string=? act "ingest")
                        (let* ((prog (%str (json-get obj "progressive_org") ""))
                               (tasks (%list (json-get obj "ready_tasks")))
                               (repl? (%bool (json-get obj "replace_backbone") #f))
                               (res (epoch-ingest-dispatch-alist!
                                      coord
                                      `((progressive-org . ,prog)
                                        (ready-tasks . ,tasks))
                                      repl?)))
                          (write-json-response! resp OK (%alist->json-hash res))))
                       ((string=? act "claim")
                        (let* ((tid (json-get obj "task_id"))
                               (pid (json-get obj "peer_id"))
                               (exp-ep (json-get obj "expected_epoch")))
                          (if (and tid pid (fixnum? exp-ep))
                            (let ((r (peer-cas-claim-task! coord tid pid exp-ep)))
                              (write-json-response! resp OK
                                (hash ("claimed" (vector-ref r 0))
                                      ("epoch" (vector-ref r 1))
                                      ("owner" (or (vector-ref r 2) "")))))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "claim requires task_id, peer_id, and integer expected_epoch"))))))
                       ((string=? act "commit")
                        (let* ((tid (json-get obj "task_id"))
                               (pid (json-get obj "peer_id"))
                               (held (json-get obj "held_epoch")))
                          (if (and tid pid (fixnum? held))
                            (let ((ok? (peer-commit-task-done! coord tid pid held)))
                              (write-json-response! resp OK (hash ("committed" ok?))))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "commit requires task_id, peer_id, and integer held_epoch"))))))
                       ((string=? act "compact")
                        (let* ((bb (%str (json-get obj "backbone") ""))
                               (res (epoch-compact-backbone! coord bb)))
                          (write-json-response! resp OK (%alist->json-hash res))))
                       ((string=? act "render_context")
                        (write-json-response! resp OK
                          (%alist->json-hash (epoch-render-context coord))))
                       ((string=? act "optimal_period")
                        (let* ((a (json-get obj "peers"))
                               (p (json-get obj "backbone_tokens"))
                               (d (json-get obj "delta_scope_tokens")))
                          (if (and (fixnum? a) (fx> a 0)
                                   (fixnum? p) (fx> p 0)
                                   (fixnum? d) (fx>= d 0))
                            (write-json-response! resp OK
                              (hash ("optimal_period" (compute-optimal-epoch-period a p d))))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "optimal_period requires positive integer peers, backbone_tokens, and non-negative delta_scope_tokens"))))))
                       (else
                        (write-json-response! resp Bad-Request
                          (hash ("error" "unknown epoch action")))))))))
              (else
               (write-json-response! resp Method-Not-Allowed
                 (hash ("error" "use GET or POST /v1/graph-kv/epoch")))))))

        ;; 2. GET/POST /v1/graph-kv/consult
        ;; Accepts verbatim `marlin.search.v1.EvidenceFrontier` JSON fields.
        (lambda ((req : Request) (resp : ResponseHandler))
          (let ((m (Request-method req)))
            (cond
              ((string=? m "GET")
               (write-json-response! resp OK
                 (%alist->json-hash (peer-read-shared-feedback coord))))
              ((string=? m "POST")
               (let ((obj (read-request-json req)))
                 (if (not (hash-table? obj))
                   (write-json-response! resp Bad-Request
                     (hash ("error" "expected JSON object")))
                   (let ((act (%str (json-get obj "action") "route")))
                     (cond
                       ((string=? act "feedback")
                        (write-json-response! resp OK
                          (%alist->json-hash (peer-read-shared-feedback coord))))
                       ((string=? act "ttl_stats")
                        (write-json-response! resp OK
                          (%alist->json-hash (ttl-coalescer-stats ttl-coal))))
                       ((string=? act "ttl_enqueue")
                        (let* ((rid (json-get obj "request_id"))
                               (pay (json-get obj "payload"))
                               (now (%fx (json-get obj "now_ms") (now-ms)))
                               (urg? (%bool (json-get obj "urgent") #f)))
                          (if rid
                            (let ((res (ttl-coalescer-enqueue-or-flush! ttl-coal rid pay now urg?)))
                              (write-json-response! resp OK (%alist->json-hash res)))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "ttl_enqueue requires request_id"))))))
                       ((string=? act "ttl_keepalive")
                        ;; Fail closed: pricing parameters MUST be caller-supplied (never invent provider rates!).
                        (let* ((now (%fx (json-get obj "now_ms") (now-ms)))
                               (exp-c (json-get obj "expected_calls"))
                               (cp (json-get obj "c_ping"))
                               (cw (json-get obj "c_warm"))
                               (cc (json-get obj "c_cold")))
                          (if (and (fixnum? exp-c) (fx>= exp-c 0)
                                   (fixnum? cp) (fx>= cp 0)
                                   (fixnum? cw) (fx>= cw 0)
                                   (fixnum? cc) (fx>= cc 0))
                            (let ((res (ttl-coalescer-keepalive-tick! ttl-coal now exp-c cp cw cc)))
                              (write-json-response! resp OK (%alist->json-hash res)))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "ttl_keepalive requires explicit non-negative integer expected_calls, c_ping, c_warm, and c_cold"))))))
                       ((string=? act "writeback")
                        (let* ((cep (json-get obj "consult_epoch"))
                               (fid (json-get obj "finding_id"))
                               (ck-raw (json-get obj "claim_kind"))
                               (tk (json-get obj "target_key"))
                               (val (json-get obj "value"))
                               (ver-raw (json-get obj "oracle_verified"))
                               (prov-raw (json-get obj "provider")))
                          (if (and (fixnum? cep)
                                   fid
                                   (string? ck-raw) (fx> (string-length ck-raw) 0)
                                   tk
                                   (boolean? ver-raw)
                                   (string? prov-raw) (fx> (string-length prov-raw) 0))
                            (let ((tier (apply-frontier-feedback-writeback!
                                          coord cep fid
                                          (string->symbol ck-raw) tk val ver-raw
                                          (string->symbol prov-raw))))
                              (write-json-response! resp OK
                                (hash ("tier" (%sym->json-str tier))
                                      ("epoch" (coordinator-current-epoch coord)))))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "writeback requires integer consult_epoch, finding_id, non-empty claim_kind, target_key, boolean oracle_verified, and non-empty provider"))))))
                       ((string=? act "route")
                        (let* ((cap-raw (json-get obj "capability"))
                               (cap (if (not cap-raw)
                                      'structural-local
                                      (%json-str->capability cap-raw))))
                          (if (not cap)
                            (write-json-response! resp Bad-Request
                              (hash ("error" "unknown capability: expected structural_local, world_knowledge, deep_code_audit, or adversarial_red_team")))
                            (let* ((req-repo? (%bool (json-get obj "requires_repo_context") #t))
                                   (dist-ready? (%bool (json-get obj "distilled_ready") #t))
                                   (defeaters (%list (json-get obj "defeaters")))
                                   (open-f (%list (json-get obj "open_frontiers")))
                                   (ambig-b (%list (json-get obj "ambiguous_branches")))
                                   (ep-status-str (%str (json-get obj "epistemic_status") ""))
                                   (ep-status (if (> (string-length ep-status-str) 0)
                                                (string->symbol ep-status-str)
                                                'unknown))
                                   (total-m1 (%fx (json-get obj "total_m1_claims")
                                                  (length (%list (json-get obj "reusable_claims")))))
                                   (conf-cnt (%fx (json-get obj "conflict_count")
                                                  (length (%list (json-get obj "conflicts")))))
                                   (receipt
                                    `((reusable-claims . ,(%list (json-get obj "reusable_claims")))
                                      (invalidated-claims . ,(%list (json-get obj "invalidated_claims")))
                                      (neg-expansions . ,(%list (json-get obj "neg_expansions")))
                                      (conflicts . ,(%list (json-get obj "conflicts")))))
                                   (ev-vec
                                    (and (or (pair? open-f)
                                             (pair? ambig-b)
                                             (> conf-cnt 0)
                                             (> total-m1 0)
                                             (not (eq? ep-status 'unknown)))
                                         (vector 'evidence-receipt
                                                 (coordinator-current-epoch coord)
                                                 total-m1
                                                 0
                                                 (list->vector ambig-b)
                                                 conf-cnt
                                                 '#()
                                                 (list->vector open-f)
                                                 ep-status)))
                                   (sig (receipt-alist->consultation-signals
                                          receipt cap req-repo? dist-ready? ev-vec defeaters))
                                   (decision (select-consultation-action sig))
                                   (ht (hash ("action" (%sym->json-str decision))
                                             ("capability" (%sym->json-str cap))
                                             ("epoch" (coordinator-current-epoch coord)))))
                              (when (eq? decision 'consult-frontier)
                                (let ((pkt (build-distilled-frontier-packet-from-alist
                                             coord receipt cap
                                             (%list (json-get obj "focus_slices"))
                                             (%fx (json-get obj "raw_bytes") 0)
                                             open-f)))
                                  (hash-put! ht "distilled_packet"
                                    (hash ("consult_epoch" (distilled-frontier-packet-consult-epoch pkt))
                                          ("backbone_hash" (distilled-frontier-packet-backbone-hash pkt))
                                          ("m1_citations" (distilled-frontier-packet-m1-citations pkt))
                                          ("conflicts" (distilled-frontier-packet-conflicts pkt))
                                          ("open_frontiers" (distilled-frontier-packet-open-frontiers pkt))
                                          ("focus_slices" (distilled-frontier-packet-focus-slices pkt))
                                          ("raw_bytes" (distilled-frontier-packet-raw-bytes pkt))
                                          ("distilled_bytes" (distilled-frontier-packet-distilled-bytes pkt))))))
                              (write-json-response! resp OK ht)))))
                       (else
                        (write-json-response! resp Bad-Request
                          (hash ("error" "unknown consult action")))))))))
              (else
               (write-json-response! resp Method-Not-Allowed
                 (hash ("error" "use GET or POST /v1/graph-kv/consult")))))))

        ;; 3. POST /v1/graph-kv/reconcile
        (lambda ((req : Request) (resp : ResponseHandler))
          (if (not (string=? (Request-method req) "POST"))
            (write-json-response! resp Method-Not-Allowed
              (hash ("error" "use POST /v1/graph-kv/reconcile")))
            (let ((obj (read-request-json req)))
              (if (not (hash-table? obj))
                (write-json-response! resp Bad-Request
                  (hash ("error" "expected JSON object")))
                ;; Narrow catch ONLY on explicit `c11-custody-contract-error`:
                ;; client contract violations map to HTTP 400 while unexpected
                ;; internal faults propagate honestly instead of being masked!
                (with-catch
                  (lambda (e)
                    (if (c11-custody-contract-error? e)
                      (write-json-response! resp Bad-Request
                        (hash ("error" (c11-custody-contract-error-message e))))
                      (raise e)))
                  (lambda ()
                    (let ((act (%str (json-get obj "action") "reconcile")))
                      (cond
                        ((string=? act "register_backbone")
                         (let ((skey (json-get obj "session_key")))
                           (if skey
                             (let ((cid (c11-custody-register-backbone!
                                          custody skey
                                          (%list (json-get obj "tokens"))
                                          (%list (json-get obj "fact_keys")))))
                               (write-json-response! resp OK (hash ("cid" cid))))
                             (write-json-response! resp Bad-Request
                               (hash ("error" "register_backbone requires session_key"))))))
                        ((string=? act "fork_session")
                         (let ((pkey (json-get obj "parent_key"))
                               (ckey (json-get obj "child_key")))
                           (if (and pkey ckey)
                             (let ((cid (c11-custody-fork-session!
                                          custody pkey ckey
                                          (%list (json-get obj "extra_tokens"))
                                          (%list (json-get obj "extra_fact_keys")))))
                               (write-json-response! resp OK (hash ("cid" cid))))
                             (write-json-response! resp Bad-Request
                               (hash ("error" "fork_session requires parent_key and child_key"))))))
                        ((string=? act "lookup_radix")
                         (let* ((skey (json-get obj "session_key"))
                                (bid (if skey (c11-custody-lookup-radix custody skey) -1)))
                           (write-json-response! resp OK
                             (hash ("hit" (fx>= bid 0)) ("block_id" bid)))))
                        ((string=? act "submit_gpu_ticket")
                         (let ((n (c11-custody-submit-gpu-ticket! custody (json-get obj "session_key"))))
                           (write-json-response! resp OK (hash ("inflight_tickets" n)))))
                        ((string=? act "retire_gpu_ticket")
                         (let ((res (c11-custody-retire-gpu-ticket! custody (json-get obj "session_key"))))
                           (write-json-response! resp OK (%alist->json-hash res))))
                        ((string=? act "bind_live_session")
                         (let ((sid (json-get obj "session_id"))
                               (fks (json-get obj "fact_keys")))
                           (if (and (%nonempty-str? sid) (%valid-fact-key-list? fks))
                             (let ((cnt (bind-live-session-facts! sid fks)))
                               (write-json-response! resp OK
                                 (hash ("session_id" sid) ("bound_fact_count" cnt))))
                             (write-json-response! resp Bad-Request
                               (hash ("error" "bind_live_session requires non-empty string session_id and non-empty string array fact_keys"))))))
                        ((string=? act "reconcile")
                         (let* ((inv-c (%list (json-get obj "invalidated_claims")))
                                (s-drf (%list (json-get obj "structural_drifted")))
                                (neg-e (%list (json-get obj "neg_expansions")))
                                (kv-r (%list (json-get obj "kv_rejected")))
                                (receipt
                                 `((invalidated-claims . ,inv-c)
                                   (structural-drifted . ,s-drf)
                                   (neg-expansions . ,neg-e)
                                   (kv-rejected . ,kv-r)))
                                (res (c11-custody-ingest-reconcile! custody receipt))
                                (live-rel (resolve-and-schedule-live-releases!
                                            (append inv-c s-drf neg-e kv-r)))
                                (ht (%alist->json-hash res)))
                           (hash-put! ht "live_sessions_scheduled_release" live-rel)
                           (write-json-response! resp OK ht)))
                        (else
                         (write-json-response! resp Bad-Request
                           (hash ("error" "unknown reconcile action"))))))))))))

        ;; 4. Native in-process live session fact-binding hook for `/v1/{completions,chat/completions}`
        bind-live-session-facts!))))
