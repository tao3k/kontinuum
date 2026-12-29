;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   MeshGatewayCodec
;;;
;;; Profile-driven model descriptor resolution (bridging `profiles/inference/objects.ss`
;;; into `server/http-plane/features/cluster-gateway`), fail-closed request validators, dynamic `/v1/models` and
;;; `/health` JSON builders (zero hardcoded model literals), top-expert extraction,
;;; and pure-Scheme contract admission predicate.
;;; Pure-Scheme, ZERO raw mutex locking, ZERO C/FFI, strictly typed.

(export +mesh-gateway-max-id-len+
        +mesh-gateway-max-prompt-len+
        +mesh-gateway-max-tokens-limit+
        +mesh-gateway-max-k-cap+
        +mesh-gateway-default-max-conns+
        mesh-gateway-model-spec
        make-mesh-gateway-model-spec
        mesh-gateway-model-spec?
        mesh-gateway-model-spec-id
        mesh-gateway-model-spec-label
        mesh-gateway-model-spec-profile-id
        mesh-gateway-model-spec-family
        mesh-gateway-model-spec-gguf-path
        mesh-gateway-model-spec-kidx-path
        mesh-gateway-model-spec-size-gb
        mesh-gateway-model-spec-layers
        mesh-gateway-model-spec-early-layer
        mesh-gateway-model-spec-vocab-size
        mesh-gateway-model-spec-hidden-dim
        mesh-gateway-model-spec-weight-dtype
        mesh-gateway-model-spec-attention-kind
        mesh-gateway-model-spec-ffn-kind
        mesh-gateway-model-spec-wave
        mesh-gateway-model-spec-k-max
        mesh-gateway-supported-profiles
        mesh-gateway-resolve-model-spec
        mesh-gateway-profile-model-spec
        mesh-gateway-models-from-dynamic-config
        mesh-gateway-alist-ref
        mesh-gateway-id-safe?
        mesh-gateway-model-name-safe?
        mesh-gateway-prompt-within-limit?
        mesh-gateway-verdict-valid?
        mesh-gateway-validate-emmu-session-id
        mesh-gateway-validate-chat-request
        mesh-gateway-extract-top-experts
        mesh-gateway-meta-hash
        mesh-gateway-error-hash
        mesh-gateway-model-entry->json
        mesh-gateway-health-json
        mesh-gateway-models-json
        mesh-gateway-supported-profiles-json
        mesh-gateway-contract-admitted?)

(import (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/profiles/inference/objects
        (only-in :tao3k/kontinuum/profiles/config/objects
                 model-catalog-desc?
                 model-catalog-desc-default-model-id
                 model-catalog-desc-active-profile-ids)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(declare (block) (standard-bindings) (extended-bindings))

(def +mesh-gateway-max-id-len+        128)
(def +mesh-gateway-max-prompt-len+    65536)
(def +mesh-gateway-max-tokens-limit+  16384)
(def +mesh-gateway-max-k-cap+         16)
(def +mesh-gateway-default-max-conns+ 128)

;; Profile-derived active model descriptor loaded into the serving gateway.
(defstruct mesh-gateway-model-spec
  (id
   label
   profile-id
   family
   gguf-path
   kidx-path
   size-gb
   layers
   early-layer
   vocab-size
   hidden-dim
   weight-dtype
   attention-kind
   ffn-kind
   wave
   k-max)
  transparent: #t)

(def (mesh-gateway-alist-ref alist key (default #f))
  (let ((p (assoc key alist)))
    (if p (cdr p) default)))

(def (%has-control-or-crlf-char? str) => :boolean
  (let ((n (string-length str)))
    (if (let lp ((i 0))
          (if (fx>= i n)
            #f
            (let ((code (char->integer (string-ref str i))))
              (if (or (fx< code 32) (fx= code 127))
                #t
                (lp (fx+ i 1))))))
      #t
      #f)))

(def (%has-nul-char? str) => :boolean
  (let ((n (string-length str)))
    (if (let lp ((i 0))
          (if (fx>= i n)
            #f
            (if (fx= (char->integer (string-ref str i)) 0)
              #t
              (lp (fx+ i 1)))))
      #t
      #f)))

(def (mesh-gateway-id-safe? s) => :boolean
  (if (and (string? s)
           (fx> (string-length s) 0)
           (fx<= (string-length s) +mesh-gateway-max-id-len+)
           (not (%has-control-or-crlf-char? s)))
    #t
    #f))

(def (mesh-gateway-model-name-safe? s) => :boolean
  (mesh-gateway-id-safe? s))

(def (mesh-gateway-prompt-within-limit? s) => :boolean
  (if (and (string? s)
           (fx<= (string-length s) +mesh-gateway-max-prompt-len+)
           (not (%has-nul-char? s)))
    #t
    #f))

;; Fail-closed feedback verdict predicate: strictly "absorb" or "reject".
(def (mesh-gateway-verdict-valid? s) => :boolean
  (if (and (string? s)
           (or (string=? s "absorb")
               (string=? s "reject")))
    #t
    #f))

;; ============================================================================
;; Profile-Driven Model Specification Resolution (`profiles/inference/objects`)
;; ============================================================================

(def (mesh-gateway-supported-profiles)
  (list-model-profiles))

(def (%profile-slot-or prof slot default-val)
  (if (not (object? prof))
    default-val
    (case slot
      ((profile-id)     (if (.has? prof profile-id)     (.@ prof profile-id)     default-val))
      ((family)         (if (.has? prof family)         (.@ prof family)         default-val))
      ((n-layers)       (if (.has? prof n-layers)       (.@ prof n-layers)       default-val))
      ((vocab-size)     (if (.has? prof vocab-size)     (.@ prof vocab-size)     default-val))
      ((hidden-dim)     (if (.has? prof hidden-dim)     (.@ prof hidden-dim)     default-val))
      ((weight-dtype)   (if (.has? prof weight-dtype)   (.@ prof weight-dtype)   default-val))
      ((attention-kind) (if (.has? prof attention-kind) (.@ prof attention-kind) default-val))
      ((ffn-kind)       (if (.has? prof ffn-kind)       (.@ prof ffn-kind)       default-val))
      (else default-val))))

(def (%sym->string-or v default-str)
  (cond
   ((symbol? v) (symbol->string v))
   ((string? v) v)
   (else default-str)))

;; Resolve a user-configured profile key (symbol or string) or POO `ModelProfile.`
;; into a validated `mesh-gateway-model-spec`, returning `#f` if unknown or invalid.
(def (mesh-gateway-resolve-model-spec
       profile-ref
       gguf-path:   (gguf-path "")
       kidx-path:   (kidx-path "")
       id:          (override-id #f)
       label:       (override-label #f)
       size-gb:     (size-gb 0.0)
       early-layer: (override-early #f)
       wave:        (wave 32)
       k-max:       (k-max 4))
  (let* ((prof (cond
                ((object? profile-ref) profile-ref)
                ((symbol? profile-ref) (resolve-model-profile profile-ref))
                ((string? profile-ref)
                 (and (mesh-gateway-id-safe? profile-ref)
                      (resolve-model-profile (string->symbol profile-ref))))
                (else #f))))
    (if (not prof)
      #f
      (let* ((pid     (%sym->string-or (%profile-slot-or prof 'profile-id 'unknown) "unknown"))
             (fam     (%sym->string-or (%profile-slot-or prof 'family 'generic) "generic"))
             (mid     (or override-id pid))
             (mlabel  (or override-label mid))
             (layers  (let ((n (%profile-slot-or prof 'n-layers 1)))
                        (if (and (integer? n) (> n 0)) n 1)))
             (vocab   (let ((v (%profile-slot-or prof 'vocab-size 32000)))
                        (if (and (integer? v) (> v 0)) v 32000)))
             (hdim    (let ((h (%profile-slot-or prof 'hidden-dim 1024)))
                        (if (and (integer? h) (> h 0)) h 1024)))
             (wdtype  (%sym->string-or (%profile-slot-or prof 'weight-dtype 'q4_0) "q4_0"))
             (attn    (%sym->string-or (%profile-slot-or prof 'attention-kind 'gqa) "gqa"))
             (ffn     (%sym->string-or (%profile-slot-or prof 'ffn-kind 'dense-swiglu) "dense-swiglu"))
             (early-l (if (and (integer? override-early) (> override-early 0) (<= override-early layers))
                        override-early
                        (max 1 (quotient (* layers 3) 5))))
             (sz      (if (and (real? size-gb) (finite? size-gb) (>= size-gb 0.0))
                        (/ (round (* (exact->inexact size-gb) 100.0)) 100.0)
                        0.0)))
        (if (and (mesh-gateway-model-name-safe? mid)
                 (string? gguf-path)
                 (string? kidx-path)
                 (integer? wave) (> wave 0)
                 (integer? k-max) (> k-max 0))
          (make-mesh-gateway-model-spec
            mid mlabel pid fam gguf-path kidx-path sz
            layers early-l vocab hdim wdtype attn ffn wave k-max)
          #f)))))

;; Strict constructor that raises on unknown profile or invalid spec fields.
(def (mesh-gateway-profile-model-spec
       profile-ref gguf-path kidx-path
       id:          (override-id #f)
       label:       (override-label #f)
       size-gb:     (size-gb 0.0)
       early-layer: (override-early #f)
       wave:        (wave 32)
       k-max:       (k-max 4))
  (let ((spec (mesh-gateway-resolve-model-spec
                profile-ref
                gguf-path:   gguf-path
                kidx-path:   kidx-path
                id:          override-id
                label:       override-label
                size-gb:     size-gb
                early-layer: override-early
                wave:        wave
                k-max:       k-max)))
    (unless spec
      (error "mesh-gateway: unsupported or invalid model profile"
             profile-ref (mesh-gateway-supported-profiles)))
    spec))

;; Project the active `models` Dynamic Configuration domain into ordered
;; `mesh-gateway-model-spec` records, placing `default-model-id` first and
;; preserving any caller-provided `(profile-sym . (gguf . kidx))` bindings.
(def (mesh-gateway-models-from-dynamic-config rt (path-bindings '()) (existing-specs '()))
  (if (not ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) dynamic-config-runtime?) rt))
    '()
    (let ((desc ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) dynamic-config-active-desc) rt 'models)))
      (if (not (model-catalog-desc? desc))
        '()
        (let* ((def-id   (model-catalog-desc-default-model-id desc))
               (pids     (model-catalog-desc-active-profile-ids desc))
               (find-old (lambda (pid-str)
                           (let lp ((xs existing-specs))
                             (cond
                              ((null? xs) #f)
                              ((string=? (mesh-gateway-model-spec-profile-id (car xs)) pid-str) (car xs))
                              (else (lp (cdr xs)))))))
               (specs
                 (let lp ((xs pids) (acc '()))
                   (if (null? xs)
                     (reverse acc)
                     (let* ((pid     (car xs))
                            (pid-str (symbol->string pid))
                            (bind    (assq pid path-bindings))
                            (old     (find-old pid-str))
                            (gguf    (cond
                                      ((and bind (pair? (cdr bind)) (string? (cadr bind))) (cadr bind))
                                      (old (mesh-gateway-model-spec-gguf-path old))
                                      (else "")))
                            (kidx    (cond
                                      ((and bind (pair? (cdr bind)) (string? (cddr bind))) (cddr bind))
                                      (old (mesh-gateway-model-spec-kidx-path old))
                                      (else "")))
                            (sz      (if old (mesh-gateway-model-spec-size-gb old) 0.0))
                            (sp      (mesh-gateway-resolve-model-spec
                                       pid
                                       gguf-path: gguf
                                       kidx-path: kidx
                                       size-gb:   sz)))
                       (lp (cdr xs) (if sp (cons sp acc) acc)))))))
          ;; Place the configured `default-model-id` at the head for O(1) default routing.
          (let-values (((primary rest)
                        (let lp ((xs specs) (p '()) (r '()))
                          (cond
                           ((null? xs) (values (reverse p) (reverse r)))
                           ((or (string=? (mesh-gateway-model-spec-id (car xs)) def-id)
                                (string=? (mesh-gateway-model-spec-profile-id (car xs)) def-id))
                            (lp (cdr xs) (cons (car xs) p) r))
                           (else (lp (cdr xs) p (cons (car xs) r)))))))
            (append primary rest)))))))

;; ============================================================================
;; Request Validation & Top-Expert Extraction
;; ============================================================================

(def (mesh-gateway-validate-emmu-session-id s)
  (if (mesh-gateway-id-safe? s)
    `((ok . #t) (session-id . ,s))
    '((ok . #f) (status . 400) (error . "invalid_session_id"))))

(def (%extract-optional-int obj key default-val)
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (cond
       ((and (integer? v) (exact? v)) v)
       ((and (real? v) (finite? v) (= v (truncate v))) (inexact->exact (truncate v)))
       (else 'invalid)))
    default-val))

(def (%extract-optional-str obj key default-val)
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (if (string? v) v 'invalid))
    default-val))

;; Validate and normalize an OpenAI /v1/chat/completions request object
;; BEFORE opening SSE headers or acquiring gpu-mutex.
;; Uses caller-provided `default-model:` (derived from active gateway profile config).
(def (mesh-gateway-validate-chat-request obj default-model: (default-model #f))
  (let* ((model   (%extract-optional-str obj "model" (or default-model 'missing)))
         (sess    (%extract-optional-str obj "session_id" "default-session"))
         (prompt  (http-json-extract-last-content obj "Kontinuum unified runtime."))
         (max-tok (%extract-optional-int obj "max_tokens" 6))
         (k-cap   (%extract-optional-int obj "k_max" 2))
         (stream? (http-json-extract-bool obj "stream" #t))
         (paged?  (http-json-extract-bool obj "paged_bank" #f)))
    (cond
     ((eq? model 'missing)
      '((ok . #f) (status . 400) (error . "missing_model_name")))
     ((or (eq? model 'invalid) (not (mesh-gateway-model-name-safe? model)))
      '((ok . #f) (status . 400) (error . "invalid_model_name")))
     ((or (eq? sess 'invalid) (not (mesh-gateway-id-safe? sess)))
      '((ok . #f) (status . 400) (error . "invalid_session_id")))
     ((not (mesh-gateway-prompt-within-limit? prompt))
      '((ok . #f) (status . 400) (error . "invalid_prompt_payload")))
     ((or (eq? max-tok 'invalid)
          (< max-tok 1)
          (> max-tok +mesh-gateway-max-tokens-limit+))
      '((ok . #f) (status . 400) (error . "invalid_max_tokens")))
     ((or (eq? k-cap 'invalid)
          (< k-cap 1)
          (> k-cap +mesh-gateway-max-k-cap+))
      '((ok . #f) (status . 400) (error . "invalid_k_max")))
     (else
      `((ok         . #t)
        (model      . ,model)
        (prompt     . ,prompt)
        (max-tokens . ,max-tok)
        (stream?    . ,stream?)
        (session-id . ,sess)
        (paged?     . ,paged?)
        (k-cap      . ,k-cap))))))

(def (mesh-gateway-extract-top-experts eids-u32 layers wave k-max n-experts)
  (let ((out (make-vector layers #f))
        (lstride (fx* wave k-max)))
    (let loop-l ((L 0))
      (when (fx< L layers)
        (let ((counts (make-u32vector n-experts 0)))
          (let loop-b ((b 0))
            (when (fx< b wave)
              (let loop-k ((k 0))
                (when (fx< k k-max)
                  (let ((e (u32vector-ref eids-u32 (fx+ (fx* L lstride) (fx* b k-max) k))))
                    (when (fx< e n-experts)
                      (u32vector-set! counts e (fx+ 1 (u32vector-ref counts e)))))
                  (loop-k (fx+ k 1))))
              (loop-b (fx+ b 1))))
          (let ((e0 0) (c0 -1) (e1 1) (c1 -1))
            (let loop-e ((e 0))
              (when (fx< e n-experts)
                (let ((c (u32vector-ref counts e)))
                  (cond ((fx> c c0) (set! e1 e0) (set! c1 c0) (set! e0 e) (set! c0 c))
                        ((fx> c c1) (set! e1 e) (set! c1 c))))
                (loop-e (fx+ e 1))))
            (let ((v (make-u32vector 2 0)))
              (u32vector-set! v 0 e0)
              (u32vector-set! v 1 e1)
              (vector-set! out L v))))
        (loop-l (fx+ L 1))))
    out))

;; ============================================================================
;; Dynamic Response JSON Builders (Zero Hardcoded Models)
;; ============================================================================

(def (%req-alist-ref a k)
  (let ((p (assoc k a)))
    (if p (cdr p) (error "mesh-gateway missing key" k))))

(def (mesh-gateway-meta-hash res)
  (list->hash-table
    `(("cache_engine"           . "emmu-cache")
      ("emmu_cache_native_only" . 1)
      ("emmu_slot"              . ,(%req-alist-ref res 'emmu-slot))
      ("emmu_epoch"             . ,(%req-alist-ref res 'emmu-epoch))
      ("emmu_ghost_hit"         . ,(%req-alist-ref res 'emmu-ghost))
      ("path"                   . ,(%req-alist-ref res 'path))
      ("endo_conf"              . ,(%req-alist-ref res 'endo-conf))
      ("ood_flagged"            . ,(%req-alist-ref res 'ood-flagged))
      ("aux_router_ram_mb"      . 0)
      ("phys_mb"                . ,(%req-alist-ref res 'phys-mb))
      ("mtl_mb"                 . ,(%req-alist-ref res 'mtl-mb))
      ("paged_active_clusters"  . ,(%req-alist-ref res 'paged-active))
      ("paged_total_clusters"   . ,(%req-alist-ref res 'paged-total))
      ("paged_cold_parked"      . ,(%req-alist-ref res 'paged-parked))
      ("paged_unique_subwords"  . ,(%req-alist-ref res 'paged-uniq))
      ("paged_recalled"         . ,(%req-alist-ref res 'paged-recall))
      ("paged_recall_syscalls"  . ,(%req-alist-ref res 'paged-rsys))
      ("paged_ghost_hamming"    . ,(%req-alist-ref res 'paged-ham)))))

(def (mesh-gateway-error-hash res)
  (list->hash-table
    `(("ok" . #f)
      ("error" . ,(%req-alist-ref res 'error)))))

(def (mesh-gateway-model-entry->json spec)
  (list->hash-table
    `(("id"             . ,(mesh-gateway-model-spec-id spec))
      ("object"         . "model")
      ("profile"        . ,(mesh-gateway-model-spec-profile-id spec))
      ("family"         . ,(mesh-gateway-model-spec-family spec))
      ("size_gb"        . ,(mesh-gateway-model-spec-size-gb spec))
      ("layers"         . ,(mesh-gateway-model-spec-layers spec))
      ("vocab"          . ,(mesh-gateway-model-spec-vocab-size spec))
      ("hidden_dim"     . ,(mesh-gateway-model-spec-hidden-dim spec))
      ("weight_dtype"   . ,(mesh-gateway-model-spec-weight-dtype spec))
      ("attention_kind" . ,(mesh-gateway-model-spec-attention-kind spec))
      ("ffn_kind"       . ,(mesh-gateway-model-spec-ffn-kind spec)))))

(def (%sum-models-gb active-models)
  (let lp ((ms active-models) (acc 0.0))
    (if (null? ms)
      (/ (round (* acc 100.0)) 100.0)
      (lp (cdr ms) (+ acc (mesh-gateway-model-spec-size-gb (car ms)))))))

;; Dynamically formats `/health` from the gateway's active Profile-configured models.
(def (mesh-gateway-health-json (active-models '()))
  (list->hash-table
    `(("status"             . "ok")
      ("engine"             . "mesh-gateway")
      ("co_resident_models" . ,(length active-models))
      ("co_resident_gb"     . ,(%sum-models-gb active-models))
      ("models"             . ,(map mesh-gateway-model-spec-id active-models))
      ("aux_router_ram_mb"  . 0))))

;; Dynamically formats OpenAI `/v1/models` strictly from active configured models.
(def (mesh-gateway-models-json (active-models '()))
  (list->hash-table
    `(("object" . "list")
      ("data"   . ,(map mesh-gateway-model-entry->json active-models)))))

;; Exposes the complete supported `profiles/inference` catalog for server discovery.
(def (mesh-gateway-supported-profiles-json)
  (list->hash-table
    `(("object"   . "list")
      ("profiles" . ,(map symbol->string (mesh-gateway-supported-profiles))))))

(def (mesh-gateway-contract-admitted?
      h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
      co-models distinct-models reloads anon-bytes aux-ram-mb
      peak-phys-mb peak-mtl-mb darwin-hr-mb
      endo-invocs endo-ood-escs neon-used nan-inf)
  (let ((v (u32vector h200 m200 t200 chat-reqs sse-chunks sse-done nonstream-200
                      co-models distinct-models reloads anon-bytes aux-ram-mb
                      peak-phys-mb peak-mtl-mb darwin-hr-mb
                      endo-invocs endo-ood-escs neon-used nan-inf)))
    ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) unified-8d-gateway-admitted?) v)))
