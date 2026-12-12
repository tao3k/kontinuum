;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Physical 4-Tuple KV Prefix Isolation Scope (`runtime/emmu-kv/features/kv-scope/scope.ss`):
;;; enforces non-aliasing of GPU/DRAM KV cache prefixes across opaque
;;; gateway-supplied `(domain, principal, restriction_digest)` scopes
;;; paired with the engine's live `producer_key`. Policy evaluation,
;;; authorization, and trust promotion belong strictly to the external
;;; Agent Gateway (Weaver); this module performs physical KV isolation only.

(import "./types.ss"
        :std/sync/atomic
        (only-in :clan/poo/object .ref)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-kv-prefix-admit))

(export
        (interface-out KvScopeIface)
        make-kv-scope-iface (struct-out kv-scope)
        default-kv-domain
        default-kv-principal
        default-kv-restriction-digest
        default-kv-scope
        kv-scope-with-producer
        parse-kv-scope
        kv-scope-admit-prefix
        kv-scope->hash
        kv-scope-metrics
        reset-kv-scope-metrics!)

(def (%kv-json-get obj (key : :string))
  (if (hash-table? obj)
    (let ((v (hash-get obj key)))
      (if (void? v) #f v))
    #f))

(def default-kv-domain "default-domain")
(def default-kv-principal "default-principal")
(def default-kv-restriction-digest "sha256:default-restriction")

(def *kvs-admitted*            (make-atomic-fxbox 0))
(def *kvs-blocked-domain*      (make-atomic-fxbox 0))
(def *kvs-blocked-principal*   (make-atomic-fxbox 0))
(def *kvs-blocked-restriction* (make-atomic-fxbox 0))
(def *kvs-blocked-prefix*      (make-atomic-fxbox 0))

(def (reset-kv-scope-metrics!)
  => :void
  (atomic-fxbox-set! *kvs-admitted* 0 (memory-order release))
  (atomic-fxbox-set! *kvs-blocked-domain* 0 (memory-order release))
  (atomic-fxbox-set! *kvs-blocked-principal* 0 (memory-order release))
  (atomic-fxbox-set! *kvs-blocked-restriction* 0 (memory-order release))
  (atomic-fxbox-set! *kvs-blocked-prefix* 0 (memory-order release))
  (void))

(def (kv-scope-metrics)
  (hash ("kv_prefix_admitted" (atomic-fxbox-ref *kvs-admitted* (memory-order acquire)))
        ("kv_prefix_blocked_domain" (atomic-fxbox-ref *kvs-blocked-domain* (memory-order acquire)))
        ("kv_prefix_blocked_principal" (atomic-fxbox-ref *kvs-blocked-principal* (memory-order acquire)))
        ("kv_prefix_blocked_restriction" (atomic-fxbox-ref *kvs-blocked-restriction* (memory-order acquire)))
        ("kv_prefix_blocked_prefix" (atomic-fxbox-ref *kvs-blocked-prefix* (memory-order acquire)))))

(def (%nonempty-str? v)
  => :boolean
  (and (string? v) (fx> (string-length v) 0)))

(def (%opt-str obj (key : :string) (default-val : :string))
  => :string
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (if (%nonempty-str? v) v default-val))
    default-val))

(def (%make-scope-key (dom : :string) (prin : :string) (rdig : :string) (pkey : :string))
  => :string
  (string-append dom "|" prin "|" rdig "|" pkey))

;;; Opaque physical KV cache isolation tuple attached to live requests and
;;; pinned HBM/DRAM session/spine entries.
(defstruct kv-scope
  ((domain              : :string)
   (principal           : :string)
   (restriction-digest  : :string)
   (producer-key        : :string)
   (composite-scope-key : :string)
   (explicit?           : :boolean))
  final: #t)

(def (default-kv-scope (producer-key : :string := "1:0:1:16"))
  => kv-scope
  (make-kv-scope
    default-kv-domain
    default-kv-principal
    default-kv-restriction-digest
    producer-key
    (%make-scope-key default-kv-domain default-kv-principal default-kv-restriction-digest producer-key)
    #f))

(def (kv-scope-with-producer (scope : kv-scope) (producer-key : :string))
  => kv-scope
  (using (sc scope :- kv-scope)
    (if (string=? sc.producer-key producer-key)
      sc
      (make-kv-scope
        sc.domain
        sc.principal
        sc.restriction-digest
        producer-key
        (%make-scope-key sc.domain sc.principal sc.restriction-digest producer-key)
        sc.explicit?))))

;;; Parse an optional opaque `"kv_scope"` object from an OpenAI or
;;; `context_graph` request payload.
(def (parse-kv-scope (req-obj :~ hash-table?) (live-producer-key : :string))
  => kv-scope
  (let* ((top-scope (%kv-json-get req-obj "kv_scope"))
         (cg-obj    (%kv-json-get req-obj "context_graph"))
         (cg-scope  (and (hash-table? cg-obj) (%kv-json-get cg-obj "kv_scope")))
         (scope-obj (cond
                     ((hash-table? top-scope) top-scope)
                     ((hash-table? cg-scope)  cg-scope)
                     (else #f))))
    (if (not scope-obj)
      (default-kv-scope live-producer-key)
      (let* ((dom  (%opt-str scope-obj "domain" default-kv-domain))
             (prin (%opt-str scope-obj "principal" default-kv-principal))
             (rdig (%opt-str scope-obj "restriction_digest" default-kv-restriction-digest)))
        (make-kv-scope
          dom prin rdig live-producer-key
          (%make-scope-key dom prin rdig live-producer-key)
          #t)))))

;;; Physical 4-tuple KV prefix reuse check (`domain x principal x
;;; restriction_digest x producer_key|prefix`).
(def (kv-scope-admit-prefix (cached : kv-scope)
                            (req : kv-scope)
                            (cached-prefix : :string := "")
                            (req-prefix : :string := "")
                            (record-metrics? : :boolean := #t))
  (using ((c cached :- kv-scope)
          (r req :- kv-scope))
    (let* ((cp (if (fx> (string-length cached-prefix) 0)
                 (string-append c.producer-key "|" cached-prefix)
                 c.producer-key))
           (rp (if (fx> (string-length req-prefix) 0)
                 (string-append r.producer-key "|" req-prefix)
                 r.producer-key))
           (dec (agentic-ai-lab-ai-agentic-context-kv-prefix-admit
                  c.domain c.principal c.restriction-digest cp
                  r.domain r.principal r.restriction-digest rp))
           (ok? (eq? (.ref dec 'reuse-admitted?) #t))
           (rsn-sym (.ref dec 'reason))
           (rsn (symbol->string rsn-sym)))
      (when record-metrics?
        (cond
         (ok? (atomic-fxbox-fetch-add! *kvs-admitted* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'cross-domain-kv-blocked)
          (atomic-fxbox-fetch-add! *kvs-blocked-domain* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'cross-principal-kv-blocked)
          (atomic-fxbox-fetch-add! *kvs-blocked-principal* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'restriction-mismatch-kv-blocked)
          (atomic-fxbox-fetch-add! *kvs-blocked-restriction* 1 (memory-order relaxed)))
         (else
          (atomic-fxbox-fetch-add! *kvs-blocked-prefix* 1 (memory-order relaxed)))))
      (values ok? rsn))))

(def (kv-scope->hash (scope : kv-scope) (kv-decision-reason : :string := ""))
  (using (sc scope :- kv-scope)
    (let ((ht (hash ("domain" sc.domain)
                    ("principal" sc.principal)
                    ("restriction_digest" sc.restriction-digest)
                    ("producer_key" sc.producer-key))))
      (when (%nonempty-str? kv-decision-reason)
        (hash-put! ht "kv_prefix_decision"
                   (hash ("reuse_admitted" (string=? kv-decision-reason "isolated-prefix-reusable"))
                         ("reason" kv-decision-reason))))
      ht)))

(defstruct %kv-scope-adapter () final: #t)

(defmethod {default-scope %kv-scope-adapter}
  (lambda (_self producer-key) (default-kv-scope producer-key)))
(defmethod {with-producer %kv-scope-adapter}
  (lambda (_self scope producer-key) (kv-scope-with-producer scope producer-key)))
(defmethod {parse-scope %kv-scope-adapter}
  (lambda (_self req-obj live-producer-key) (parse-kv-scope req-obj live-producer-key)))
(defmethod {admit-prefix %kv-scope-adapter}
  (lambda (_self cached req cached-prefix req-prefix)
    (kv-scope-admit-prefix cached req cached-prefix req-prefix)))
(defmethod {scope->hash %kv-scope-adapter}
  (lambda (_self scope decision-reason) (kv-scope->hash scope decision-reason)))
(defmethod {metrics %kv-scope-adapter}
  (lambda (_self) (kv-scope-metrics)))
(defmethod {reset-metrics! %kv-scope-adapter}
  (lambda (_self) (reset-kv-scope-metrics!)))

(def (make-kv-scope-iface)
  (KvScopeIface (make-%kv-scope-adapter)))
