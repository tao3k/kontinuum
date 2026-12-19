;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Objects: `server/wire/features/route-dispatch/objects.ss`
;;;
;;; Pure-Scheme multi-platform `:clan/poo` + tracked CLOS-MOP implementation of
;;; `UnifiedHttpServingDispatch` (`REQ-DELC-62`):
;;;   1. Single canonical 4-gate fail-closed ingress firewall shared by ALL 4
;;;      serving stacks (`http-plane`, `delimited-control`, `idwr-mesh`, `delta-strata`):
;;;        Gate 1: Canonical route allowlist & path-smuggling rejection (`404`).
;;;        Gate 2: Raw body byte-size ceiling BEFORE JSON parsing (`413`).
;;;        Gate 3: Canonical inference payload firewall (`validate-canonical-generate-request`
;;;                + finite `temperature`/`top_p` + bounded `max_tokens`) (`400`).
;;;        Gate 4: Unified `memory-governor-admit-allowed?` admission (`503`).
;;;   2. Lock-free atomic-box COW backend registry (`0` mutexes on hot dispatch).
;;;   3. Wait-free atomic rejection/admission telemetry across all stacks.
;;;
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO raw `mutex-lock!`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .mix .o force-object object?)
        (only-in :clan/poo/mop .defgeneric prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        (only-in :tao3k/kontinuum/runtime/residency/features/memory-governor/admission-gate
                 memory-governor-admit-allowed?
                 memory-governor-record-reject!)
        :tao3k/kontinuum/server/wire/route-contract
        "types.ss")

(export
  +DEFAULT-MAX-HTTP-BODY-BYTES+
  +DEFAULT-MAX-TOKENS-CEILING+
  create-unified-route-dispatcher
  default-unified-route-dispatcher
  register-unified-route-backend!
  lookup-unified-route-backend
  unified-route-dispatcher-stats
  unified-validate-canonical-chat-ingress
  unified-dispatch-canonical-chat!
  ;; Tracked CLOS-MOP & `:clan/poo` Dispatcher Prototype
  route-validate-ingress
  route-dispatch-backend!
  UnifiedRouteDispatcher.
  derive-unified-route-dispatcher
  RouteDispatchExports
  EnableRouteDispatch)

(declare (block) (standard-bindings) (extended-bindings))

(def +DEFAULT-MAX-HTTP-BODY-BYTES+ 33554432)
(def +DEFAULT-MAX-TOKENS-CEILING+    65536)

(def (create-unified-route-dispatcher) => unified-route-dispatcher
  (make-unified-route-dispatcher
    (make-atomic-box '())
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def default-unified-route-dispatcher (create-unified-route-dispatcher))

(def (register-unified-route-backend! (disp : unified-route-dispatcher)
                                      (backend-id : :symbol)
                                      (handler : :procedure)
                                      (max-body-bytes : :fixnum := +DEFAULT-MAX-HTTP-BODY-BYTES+)
                                      (require-memory-admit? : :boolean := #t))
  (let ((desc (make-route-backend-descriptor
                backend-id (fxmax 256 max-body-bytes) require-memory-admit? handler)))
    (atomic-box-update! (unified-route-dispatcher-backends-box disp)
      (lambda (cur)
        (cons desc
              (filter (lambda (d) (not (eq? (route-backend-descriptor-backend-id d) backend-id))) cur))))
    desc))

(def (lookup-unified-route-backend (disp : unified-route-dispatcher)
                                   (backend-id : :symbol))
  (let lp ((xs (atomic-box-ref (unified-route-dispatcher-backends-box disp) 'acquire)))
    (cond
      ((null? xs) #f)
      ((eq? (route-backend-descriptor-backend-id (car xs)) backend-id) (car xs))
      (else (lp (cdr xs))))))

(def (unified-route-dispatcher-stats (disp : unified-route-dispatcher)) => :list
  (list (cons 'backends        (length (atomic-box-ref (unified-route-dispatcher-backends-box disp) 'acquire)))
        (cons 'admitted        (atomic-fxbox-ref (unified-route-dispatcher-admitted-box disp) 'acquire))
        (cons 'rejected-route  (atomic-fxbox-ref (unified-route-dispatcher-rejected-route-box disp) 'acquire))
        (cons 'rejected-size   (atomic-fxbox-ref (unified-route-dispatcher-rejected-size-box disp) 'acquire))
        (cons 'rejected-bounds (atomic-fxbox-ref (unified-route-dispatcher-rejected-bounds-box disp) 'acquire))
        (cons 'rejected-memory (atomic-fxbox-ref (unified-route-dispatcher-rejected-memory-box disp) 'acquire))))

;; Strict path-smuggling & canonical route gate.
(def (%path-has-smuggling? (path : :string)) => :boolean
  (let ((n (string-length path)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let ((c (string-ref path i)))
          (cond
            ((or (char=? c #\nul) (char=? c #\?) (char=? c #\#) (char=? c #\\)) #t)
            ((and (char=? c #\.) (fx< (fx+ i 1) n) (char=? (string-ref path (fx+ i 1)) #\.)) #t)
            (else (lp (fx+ i 1)))))))))

;; Additional numeric parameter bounds checked uniformly across ALL 4 HTTP stacks.
(def (%check-extra-inference-bounds obj)
  (cond
    ((not (hash-table? obj))
     "request body must be a JSON object")
    ((and (hash-key? obj "max_tokens")
          (eq? (rc-opt-exact-int obj "max_tokens" 1 1 +DEFAULT-MAX-TOKENS-CEILING+) 'invalid))
     "invalid max_tokens: expected exact integer in [1, 32768]")
    ((and (hash-key? obj "max_completion_tokens")
          (eq? (rc-opt-exact-int obj "max_completion_tokens" 1 1 +DEFAULT-MAX-TOKENS-CEILING+) 'invalid))
     "invalid max_completion_tokens: expected exact integer in [1, 32768]")
    ((and (hash-key? obj "temperature")
          (eq? (rc-opt-finite-float obj "temperature" 0.0 0.0 2.0) 'invalid))
     "invalid temperature: expected finite float in [0.0, 2.0]")
    ((and (hash-key? obj "top_p")
          (eq? (rc-opt-finite-float obj "top_p" 1.0 0.0 1.0) 'invalid))
     "invalid top_p: expected finite float in [0.0, 1.0]")
    ((and (hash-key? obj "tools")
          (not (list? (hash-get obj "tools"))))
     "invalid tools: expected JSON array")
    (else #f)))

;; Canonical 4-gate fail-closed ingress firewall shared by ALL 4 HTTP stacks:
;;   1. Method == `"POST"` and canonical path (`/v1/chat/completions` or `/v1/completions`) with zero smuggling (`404`).
;;   2. Raw body byte length `<= max-body-bytes` (`413`).
;;   3. `validate-canonical-generate-request` + numeric bounds (`400`).
;;   4. `memory-governor-admit-allowed?` when `require-memory-admit?` is `#t` (`503`).
(def (unified-validate-canonical-chat-ingress (method : :string)
                                              (path : :string)
                                              (raw-body : :string)
                                              parsed-obj
                                              (disp : unified-route-dispatcher := default-unified-route-dispatcher)
                                              (max-body-bytes : :fixnum := +DEFAULT-MAX-HTTP-BODY-BYTES+)
                                              (require-memory-admit? : :boolean := #t))
  => route-ingress-verdict
  (cond
    ;; Gate 1a: Anti-smuggling path firewall (distinct observable security error code)
    ((%path-has-smuggling? path)
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-route-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #f 404 "route_path_smuggling"
                                 "route contains path smuggling tokens"))
    ;; Gate 1b: Canonical route allowlist
    ((or (not (string=? method "POST"))
         (not (canonical-client-route? path)))
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-route-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #f 404 "route_not_admitted"
                                 "route violates canonical OpenAI serving allowlist"))
    ;; Gate 2: Raw payload byte-size ceiling BEFORE parser/backend work
    ((fx> (string-length raw-body) max-body-bytes)
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-size-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #f 413 "payload_too_large"
                                 "request body exceeds maximum allowed byte ceiling"))
    ;; Gate 3: Canonical JSON request firewall
    ((not (hash-table? parsed-obj))
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-bounds-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #f 400 "invalid_json_body"
                                 "request body must be a valid JSON object"))
    ((or (validate-canonical-generate-request parsed-obj)
         (%check-extra-inference-bounds parsed-obj))
     => (lambda (err-msg)
          (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-bounds-box disp) 1 'acquire-release)
          (make-route-ingress-verdict #f 400 "invalid_request_error" err-msg)))
    ;; Gate 4: Unified memory-governor admission fence
    ((and require-memory-admit? (not (memory-governor-admit-allowed?)))
     (memory-governor-record-reject!)
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-rejected-memory-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #f 503 "memory_budget_exceeded"
                                 "unified memory budget saturated; failing closed before backend dispatch"))
    (else
     (atomic-fxbox-fetch-add! (unified-route-dispatcher-admitted-box disp) 1 'acquire-release)
     (make-route-ingress-verdict #t 200 "" ""))))

;; Unified firewall + wait-free backend dispatch.
;; Calls `(on-admit parsed-obj)` on admission or `(on-reject verdict)` on fail-closed denial.
(def (unified-dispatch-canonical-chat! (method : :string)
                                       (path : :string)
                                       (raw-body : :string)
                                       parsed-obj
                                       (on-admit : :procedure)
                                       (on-reject : :procedure)
                                       (disp : unified-route-dispatcher := default-unified-route-dispatcher)
                                       (max-body-bytes : :fixnum := +DEFAULT-MAX-HTTP-BODY-BYTES+)
                                       (require-memory-admit? : :boolean := #t))
  (let ((v (unified-validate-canonical-chat-ingress
             method path raw-body parsed-obj disp max-body-bytes require-memory-admit?)))
    (if (route-ingress-verdict-admitted? v)
      (on-admit parsed-obj)
      (on-reject v))))

;; ============================================================================
;; Tracked CLOS-MOP & `:clan/poo` Dispatcher Prototype
;; ============================================================================

(.defgeneric route-validate-ingress (proto disp method path raw-body parsed-obj))
(.defgeneric route-dispatch-backend! (proto disp backend-id method path raw-body parsed-obj on-reject))

(.def (UnifiedRouteDispatcher. self [AlgorithmEngineBase.])
  feature-name:           'route-dispatch
  implementation-name:    'unified-canonical-http-route-dispatcher
  zero-ffi?:              #t
  zero-hotpath-mutex?:    #t
  enforces-all-4-gates?:  #t)

(defmethod/tracked (route-validate-ingress (proto (prototype UnifiedRouteDispatcher.))
                                           disp method path raw-body parsed-obj)
  (unified-validate-canonical-chat-ingress method path raw-body parsed-obj disp))

(defmethod/tracked (route-dispatch-backend! (proto (prototype UnifiedRouteDispatcher.))
                                            disp backend-id method path raw-body parsed-obj on-reject)
  (let ((desc (lookup-unified-route-backend disp backend-id)))
    (if (not desc)
      (on-reject (make-route-ingress-verdict #f 503 "backend_unregistered"
                                             "requested serving backend is not registered"))
      (unified-dispatch-canonical-chat!
        method path raw-body parsed-obj
        (route-backend-descriptor-handler desc)
        on-reject
        disp
        (route-backend-descriptor-max-body-bytes desc)
        (route-backend-descriptor-require-memory-admit? desc)))))

(defmethod/tracked (engine-capabilities (eng (prototype UnifiedRouteDispatcher.)))
  (qualifier policy-append)
  '(canonical-route-allowlist-anti-smuggling
    pre-parse-body-size-ceiling
    shared-validate-canonical-generate-request-firewall
    unified-memory-governor-admission-fence
    lockfree-atomic-cow-backend-registry))

(force-object UnifiedRouteDispatcher.)

(def (derive-unified-route-dispatcher overrides)
  (let ((inst (.mix overrides UnifiedRouteDispatcher.)))
    (force-object inst)
    inst))

(def RouteDispatchExports
  (.o (feature := 'route-dispatch)
      (implementation := 'unified-canonical-http-serving-dispatch)
      (dispatcher := UnifiedRouteDispatcher.)
      (derive-unified-route-dispatcher := derive-unified-route-dispatcher)
      (create-unified-route-dispatcher := create-unified-route-dispatcher)
      (default-unified-route-dispatcher := default-unified-route-dispatcher)
      (register-unified-route-backend! := register-unified-route-backend!)
      (lookup-unified-route-backend := lookup-unified-route-backend)
      (unified-route-dispatcher-stats := unified-route-dispatcher-stats)
      (unified-validate-canonical-chat-ingress := unified-validate-canonical-chat-ingress)
      (unified-dispatch-canonical-chat! := unified-dispatch-canonical-chat!)))

(force-object RouteDispatchExports)

(def (EnableRouteDispatch (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (route-dispatch := RouteDispatchExports))))
    (force-object obj)
    obj))
