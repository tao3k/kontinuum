;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Online Multi-Tenant PEFT Delta-Strata REST Control Plane
;;; (`server/delta-strata-rest.ss`, ADR-0099 x Server.scheduler-plane +delta-strata).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO manual JSON formatting
;;; (`:std/encoding/json` only). Exposes:
;;;   - `parse-adapted-model-spec` (`"base:a1+a2"` OpenAI model spec routing)
;;;   - `DeltaStrataControlPlaneProto.` / `make-delta-strata-control-plane`
;;;     (mutex-serialized atomic bundle load, tight-cap swap, GPU QSBR reclaim,
;;;      tenant-isolated multi-adapter resolution, FNV-64 hibernation seal, and
;;;      `overclock-telemetry.ss` Prometheus exposition)
;;;   - `dispatch-delta-strata-route` (framework-agnostic HTTP route handler)
;;;   - `start-delta-strata-loopback-server!` / `stop-delta-strata-loopback-server!`
;;;     (ephemeral `127.0.0.1:0` HTTP/1.1 TCP server for live loopback serving)

(import :std/encoding/json
        :clan/poo/object
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/overclock-telemetry)

(export +max-rest-header-bytes+
        +max-rest-body-bytes+
        +default-rest-read-timeout-sec+
        parse-adapted-model-spec
        DeltaStrataControlPlaneProto.
        make-delta-strata-control-plane
        dispatch-delta-strata-route
        start-delta-strata-loopback-server!
        stop-delta-strata-loopback-server!)

(def +max-rest-header-bytes+         16384)
(def +max-rest-body-bytes+           (* 1024 1024))
(def +default-rest-read-timeout-sec+ 5.0)

(def (%fnv64-hex (v : :integer)) => :string
  (let* ((s   (number->string (bitwise-and v #xFFFFFFFFFFFFFFFF) 16))
         (pad (max 0 (- 16 (string-length s)))))
    (string-append (make-string pad #\0) s)))

;; Exact IEEE-754 binary32 weight-bit FNV-1a digest so even a 1-ULP LoRA weight
;; swap with identical `(bundle_id, rank, scale_bps, norm_bps)` mutates the seal!
(def (%fnv64-f32vec-mix (h0 : :integer) vec) => :integer
  (if (not (f32vector? vec))
    h0
    (let ((n (f32vector-length vec))
          (prime #x100000001B3)
          (mask  #xFFFFFFFFFFFFFFFF))
      (let lp ((i 0) (h h0))
        (if (fx>= i n)
          h
          (let* ((w  (flonum->f32-bits (f32vector-ref vec i)))
                 (h1 (bitwise-and (* (bitwise-xor h  (bitwise-and w #xFF)) prime) mask))
                 (h2 (bitwise-and (* (bitwise-xor h1 (bitwise-and (arithmetic-shift w -8) #xFF)) prime) mask))
                 (h3 (bitwise-and (* (bitwise-xor h2 (bitwise-and (arithmetic-shift w -16) #xFF)) prime) mask))
                 (h4 (bitwise-and (* (bitwise-xor h3 (bitwise-and (arithmetic-shift w -24) #xFF)) prime) mask)))
            (lp (fx+ i 1) h4)))))))

(def (%sort-by-id (ds : :list)) => :list
  (let lp ((rest ds) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond ((null? ys) (list x))
                    ((string<? (symbol->string (.@ x id))
                               (symbol->string (.@ (car ys) id)))
                     (cons x ys))
                    (else (cons (car ys) (ins (cdr ys)))))))))))

(def (%bundle-content-fnv64 bdl) => :string
  (let* ((ds (%sort-by-id (.call bdl .all-deltas)))
         (parts
           (map (lambda (d)
                  (let* ((wh0 #xCBF29CE484222325)
                         (wh1 (%fnv64-f32vec-mix wh0 (.@ d a-f32)))
                         (wh2 (%fnv64-f32vec-mix wh1 (.@ d b-f32))))
                    (string-append
                      (symbol->string (.@ d id)) "|"
                      (symbol->string (.@ d role)) "|"
                      (symbol->string (.@ d dtype)) "|"
                      (number->string (.@ d layer)) "|"
                      (symbol->string (.@ d target-module)) "|"
                      (number->string (.@ d rank)) "|"
                      (number->string (.@ d d-in)) "|"
                      (number->string (.@ d d-out)) "|"
                      (number->string (.@ d scale-bps)) "|"
                      (number->string (.@ d norm-bps)) "|"
                      (%fnv64-hex wh2))))
                ds)))
    (%fnv64-hex
      (fnv64-string
        (apply string-append
               (cons (string-append "bdl-v1|"
                                    (symbol->string (.@ bdl bundle-id)) "|"
                                    (number->string (.@ bdl domain-tag)) "|"
                                    (number->string (.@ bdl total-norm-bps)))
                     (map (lambda (s) (string-append ";" s)) parts)))))))

(def %rest-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%to-json-string obj) => :string
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

(def (%parse-json-body (body : :string))
  (with-catch (lambda (_) #f)
    (lambda ()
      (let ((obj (read-json (open-input-string body) %rest-json-opts)))
        (and (hash-table? obj) obj)))))

(def (%split-char (s : :string) (ch : :char)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n) (reverse (cons (substring s start n) acc)))
       ((char=? (string-ref s i) ch)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else (lp (fx+ i 1) start acc))))))

(def (%non-empty-token? (s : :string)) => :boolean
  (and (> (string-length s) 0)
       (let lp ((i 0) (n (string-length s)))
         (cond ((fx>= i n) #t)
               ((char-whitespace? (string-ref s i)) #f)
               (else (lp (fx+ i 1) n))))))

;; Parse OpenAI `model` field (`"base"`, `"base:a1"`, or `"base:a1+a2+..."`).
;; Returns `(values #t base-string adapter-symbol-list)` or `(values #f 'invalid-model-spec '())`.
(def (parse-adapted-model-spec (spec : :string))
  (if (not (string? spec))
    (values #f 'invalid-model-spec '())
    (let ((colon-parts (%split-char spec #\:)))
      (cond
       ((= (length colon-parts) 1)
        (let ((base (car colon-parts)))
          (if (%non-empty-token? base)
            (values #t base '())
            (values #f 'invalid-model-spec '()))))
       ((= (length colon-parts) 2)
        (let* ((base (car colon-parts))
               (rhs  (cadr colon-parts))
               (toks (%split-char rhs #\+)))
          (if (and (%non-empty-token? base)
                   (pair? toks)
                   (let lp ((xs toks))
                     (or (null? xs) (and (%non-empty-token? (car xs)) (lp (cdr xs))))))
            (values #t base (map string->symbol toks))
            (values #f 'invalid-model-spec '()))))
       (else
        (values #f 'invalid-model-spec '()))))))

(def (%domain-active-norm reg (dtag : :integer)) => :integer
  (let-values (((ok? ds) (.call reg .resolve-for-tenant dtag '())))
    (if (not ok?)
      0
      (let lp ((xs ds) (acc 0))
        (if (null? xs) acc (lp (cdr xs) (+ acc (.@ (car xs) norm-bps))))))))

(def DeltaStrataControlPlaneProto.
  (.o (:: @ [])
      norm-cap-bps: 20000
      require-compressed?: #t))

(def (make-delta-strata-control-plane (ncap-bps : :integer := 20000)
                                      (req-comp? : :boolean := #t))
  (let ((reg          (make-delta-stratum-registry ncap-bps req-comp?))
        (bundles-ht   (make-hash-table-eq))   ;; bundle-sym -> bundle-obj
        (retired-ht   (make-hash-table-eq))   ;; delta-id-sym -> retire-epoch
        (epoch-b      (box 1))
        (mtx          (make-mutex 'delta-strata-cp)))
    (def (with-lock thunk)
      (mutex-lock! mtx)
      (unwind-protect (thunk) (mutex-unlock! mtx)))
    (def (all-compressed? deltas)
      (or (not req-comp?)
          (let lp ((xs deltas))
            (cond ((null? xs) #t)
                  ((not (delta-low-rank-compressed?
                          (.@ (car xs) rank) (.@ (car xs) d-in) (.@ (car xs) d-out)))
                   #f)
                  (else (lp (cdr xs)))))))
    (.o (:: @ [DeltaStrataControlPlaneProto.])
        norm-cap-bps: ncap-bps
        require-compressed?: req-comp?
        .registry: (lambda () reg)
        .current-epoch: (lambda () (unbox epoch-b))
        .load-package!:
          (lambda ((dir : :string) (bid : :symbol) (dtag : :integer)
                   per-layer-norm-cap-bps: (lcap #f)
                   role-default: (rdef 'task-skill))
            (with-lock
              (lambda ()
                (cond
                 ((<= dtag 0) (values #f 400 'invalid-domain-tag))
                 ((hash-key? bundles-ht bid) (values #f 409 'bundle-already-loaded))
                 (else
                  (let-values (((ok? bdl bk-or-rsn)
                                (hot-load-peft-adapter-package!
                                  reg dir bid dtag
                                  role-default: rdef
                                  per-layer-norm-cap-bps: lcap
                                  require-compressed?: req-comp?)))
                    (if (not ok?)
                      (let ((code (if (memq bk-or-rsn '(norm-cap-exceeded layer-norm-cap-exceeded
                                                        not-low-rank-compressed))
                                    409
                                    400)))
                        (values #f code bk-or-rsn))
                      (begin
                        (hash-put! bundles-ht bid bdl)
                        (set-box! epoch-b (+ (unbox epoch-b) 1))
                        (values #t 200
                                (hash ("bundle" (.call bdl .summary))
                                      ("active_bank" bk-or-rsn)
                                      ("epoch" (unbox epoch-b))))))))))))
        .swap-package!:
          ;; Tight-cap atomic bundle replacement: checks `(cur - old + new) <= cap`
          ;; BEFORE mutating active registry; retires old deltas into GPU QSBR queue.
          (lambda ((old-bid : :symbol) (new-dir : :string) (new-bid : :symbol)
                   (dtag : :integer)
                   epoch: (ep-ovr #f)
                   per-layer-norm-cap-bps: (lcap #f)
                   role-default: (rdef 'task-skill))
            (with-lock
              (lambda ()
                (let ((old-bdl (hash-get bundles-ht old-bid)))
                  (cond
                   ((<= dtag 0) (values #f 400 'invalid-domain-tag))
                   ((not old-bdl) (values #f 404 'old-bundle-not-found))
                   ((not (= (.@ old-bdl domain-tag) dtag))
                    (values #f 403 'cross-tenant-swap-denied))
                   ((and (not (eq? old-bid new-bid)) (hash-key? bundles-ht new-bid))
                    (values #f 409 'new-bundle-already-loaded))
                   (else
                    (let-values (((lok? new-bdl-or-rsn)
                                  (load-peft-adapter-package
                                    new-dir new-bid dtag
                                    role-default: rdef
                                    per-layer-norm-cap-bps: lcap)))
                      (if (not lok?)
                        (values #f 409 new-bdl-or-rsn)
                        (let* ((new-ds   (.call new-bdl-or-rsn .all-deltas))
                               (old-ds   (.call old-bdl .all-deltas))
                               (cur-norm (%domain-active-norm reg dtag))
                               (old-norm (.@ old-bdl total-norm-bps))
                               (new-norm (.@ new-bdl-or-rsn total-norm-bps))
                               (eff-norm (+ (max 0 (- cur-norm old-norm)) new-norm))
                               (rep      (if (integer? ep-ovr) ep-ovr (unbox epoch-b))))
                          (cond
                           ((not (all-compressed? new-ds))
                            (values #f 409 'not-low-rank-compressed))
                           ((> eff-norm ncap-bps)
                            (values #f 409 'norm-cap-exceeded))
                           (else
                            ;; Pre-validated: retire old bundle into QSBR, then admit new bundle.
                            (for-each
                              (lambda (od)
                                (let ((oid (.@ od id)))
                                  (.call reg .retire! oid rep)
                                  (hash-put! retired-ht oid rep)))
                              old-ds)
                            (hash-remove! bundles-ht old-bid)
                            (let lp ((xs new-ds) (last-bk 0))
                              (if (null? xs)
                                (let ((sealed (make-peft-adapter-bundle
                                                new-bid dtag new-ds
                                                default-rank: (.@ new-bdl-or-rsn default-rank)
                                                default-alpha: (.@ new-bdl-or-rsn default-alpha)
                                                total-bytes: (.@ new-bdl-or-rsn total-bytes)
                                                active-bank: last-bk)))
                                  (hash-put! bundles-ht new-bid sealed)
                                  (set-box! epoch-b (+ (max (unbox epoch-b) rep) 1))
                                  (values #t 200
                                          (hash ("swapped_from"  (symbol->string old-bid))
                                                ("bundle"        (.call sealed .summary))
                                                ("retired_count" (length old-ds))
                                                ("retire_epoch"  rep)
                                                ("active_bank"   last-bk)
                                                ("epoch"         (unbox epoch-b)))))
                                (let-values (((_ok bk) (.call reg .hot-load! (car xs))))
                                  (lp (cdr xs) bk)))))))))))))))
        .reclaim!:
          (lambda ((gpu-fence-epoch : :integer))
            (with-lock
              (lambda ()
                (let ((ks (hash-keys retired-ht))
                      (reclaimed 0)
                      (blocked 0))
                  (for-each
                    (lambda (did)
                      (let-values (((rok? _rsn) (.call reg .try-reclaim! did gpu-fence-epoch)))
                        (if rok?
                          (begin
                            (hash-remove! retired-ht did)
                            (set! reclaimed (+ reclaimed 1)))
                          (set! blocked (+ blocked 1)))))
                    ks)
                  (values #t 200
                          (hash ("gpu_fence_epoch"    gpu-fence-epoch)
                                ("reclaimed_count"    reclaimed)
                                ("qsbr_blocked_count" blocked)
                                ("pending_count"      (hash-length retired-ht))
                                ("registry"           (.call reg .snapshot))))))))
        .seal-bundle!:
          (lambda ((bid : :symbol) (out-path : :string) (dtag : :integer))
            (with-lock
              (lambda ()
                (let ((bdl (hash-get bundles-ht bid)))
                  (cond
                   ((not bdl) (values #f 404 'bundle-not-found))
                   ((not (= (.@ bdl domain-tag) dtag)) (values #f 403 'cross-tenant-denied))
                   (else
                    (let ((man (save-sealed-peft-manifest! out-path bdl (unbox epoch-b))))
                      (values #t 200
                              (hash ("path"       out-path)
                                    ("bundle_id"  (symbol->string bid))
                                    ("epoch"      (hash-get man "epoch"))
                                    ("fnv64_seal" (hash-get man "fnv64_seal")))))))))))
        .verify-seal:
          (lambda ((in-path : :string))
            (let-values (((ok? res) (load-and-verify-sealed-peft-manifest in-path)))
              (if ok?
                (values #t 200 (hash ("verified" #t)
                                     ("bundle_id"  (hash-get res "bundle_id"))
                                     ("epoch"      (hash-get res "epoch"))
                                     ("fnv64_seal" (hash-get res "fnv64_seal"))
                                     ("delta_count" (length (or (hash-get res "deltas") '())))))
                (values #f 422 res))))
        .resolve-model-deltas:
          ;; Strict tenant-isolated resolution for `"base:a1+a2"` at `(layer, target-module)`.
          ;; Returns `(values #t 200 base-model delta-id-list)` or `(values #f code reason '())`.
          (lambda ((model-spec : :string) (req-domain : :integer)
                   (layer : :integer) (tmod : :symbol))
            (with-lock
              (lambda ()
                (if (<= req-domain 0)
                  (values #f 403 'invalid-domain-tag '())
                  (let-values (((pok? base bids) (parse-adapted-model-spec model-spec)))
                    (if (not pok?)
                      (values #f 400 'invalid-model-spec '())
                      (let lp ((xs bids) (acc '()))
                        (if (null? xs)
                          (values #t 200 base acc)
                          (let ((bdl (hash-get bundles-ht (car xs))))
                            (cond
                             ((not bdl) (values #f 404 'adapter-not-found '()))
                             ((not (= (.@ bdl domain-tag) req-domain))
                              (values #f 403 'cross-tenant-denied '()))
                             (else
                              (lp (cdr xs)
                                  (append acc (.call bdl .delta-ids-for layer tmod))))))))))))))
        .policy-fingerprint:
          ;; Tenant-scoped canonical policy digest for `"base:a1+a2"` including
          ;; exact IEEE-754 F32 weight-bit FNV-64 hashes (epoch-independent so
          ;; unrelated noisy-neighbor tenant loads cause ZERO false drift!).
          (lambda ((model-spec : :string) (req-domain : :integer))
            (with-lock
              (lambda ()
                (if (<= req-domain 0)
                  (values #f 403 'invalid-domain-tag)
                  (let-values (((pok? base bids) (parse-adapted-model-spec model-spec)))
                    (if (not pok?)
                      (values #f 400 'invalid-model-spec)
                      (let lp ((xs bids) (acc '()))
                        (if (null? xs)
                          (let* ((ordered (reverse acc))
                                 (payload (apply string-append
                                                 (cons (string-append "pol-v1|" base "|"
                                                                      (number->string req-domain))
                                                       (map (lambda (e)
                                                              (string-append ";" (hash-get e "bundle_id")
                                                                             "=" (hash-get e "content_fnv64")))
                                                            ordered))))
                                 (rs (.call reg .snapshot)))
                            (values #t 200
                                    (hash ("base_model"   base)
                                          ("model_spec"   model-spec)
                                          ("domain_tag"   req-domain)
                                          ("epoch"        (unbox epoch-b))
                                          ("active_bank"  (hash-get rs "active_bank"))
                                          ("bundle_seals" ordered)
                                          ("policy_seal"  (%fnv64-hex (fnv64-string payload))))))
                          (let* ((bid (car xs))
                                 (bdl (hash-get bundles-ht bid)))
                            (cond
                             ((not bdl) (values #f 404 'adapter-not-found))
                             ((not (= (.@ bdl domain-tag) req-domain))
                              (values #f 403 'cross-tenant-denied))
                             (else
                              (lp (cdr xs)
                                  (cons (hash ("bundle_id"     (symbol->string bid))
                                              ("content_fnv64" (%bundle-content-fnv64 bdl))
                                              ("total_norm_bps" (.@ bdl total-norm-bps)))
                                        acc)))))))))))))
        .list-bundles:
          (lambda ()
            (with-lock
              (lambda ()
                (hash ("epoch"        (unbox epoch-b))
                      ("norm_cap_bps" ncap-bps)
                      ("bundles"      (map (lambda (k) (.call (hash-get bundles-ht k) .summary))
                                           (hash-keys bundles-ht)))
                      ("registry"     (.call reg .snapshot))))))
        .telemetry-snapshot:
          (lambda ()
            (with-lock
              (lambda ()
                (let ((rs (.call reg .snapshot)))
                  (hash ("delta_strata" rs))))))
        .prometheus-text:
          (lambda ()
            (with-lock
              (lambda ()
                (let* ((rs (.call reg .snapshot))
                       (snap (hash ("delta_strata" rs))))
                  (render-overclock-prometheus-text snap))))))))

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
      (if (not j)
        (%err-resp 400 'invalid-json)
        (let ((dir  (hash-get j "path"))
              (bid  (hash-get j "bundle_id"))
              (dtag (hash-get j "domain_tag"))
              (lcap (hash-get j "per_layer_norm_cap_bps"))
              (rdef (hash-get j "role_default")))
          (if (not (and (string? dir) (string? bid) (integer? dtag)))
            (%err-resp 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call cp .load-package! dir (string->symbol bid) dtag
                                 per-layer-norm-cap-bps: (and (integer? lcap) lcap)
                                 role-default: (if (string? rdef) (string->symbol rdef) 'task-skill))))
              (if ok? (%ok-resp code res) (%err-resp code res))))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/swap"))
    (let ((j (%parse-json-body body)))
      (if (not j)
        (%err-resp 400 'invalid-json)
        (let ((obid (hash-get j "old_bundle_id"))
              (ndir (hash-get j "new_path"))
              (nbid (hash-get j "new_bundle_id"))
              (dtag (hash-get j "domain_tag"))
              (ep   (hash-get j "epoch"))
              (lcap (hash-get j "per_layer_norm_cap_bps")))
          (if (not (and (string? obid) (string? ndir) (string? nbid) (integer? dtag)))
            (%err-resp 400 'missing-required-fields)
            (let-values (((ok? code res)
                          (.call cp .swap-package! (string->symbol obid) ndir (string->symbol nbid) dtag
                                 epoch: (and (integer? ep) ep)
                                 per-layer-norm-cap-bps: (and (integer? lcap) lcap))))
              (if ok? (%ok-resp code res) (%err-resp code res))))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/reclaim"))
    (let ((j (%parse-json-body body)))
      (if (not (and j (integer? (hash-get j "gpu_fence_epoch"))))
        (%err-resp 400 'missing-gpu-fence-epoch)
        (let-values (((ok? code res) (.call cp .reclaim! (hash-get j "gpu_fence_epoch"))))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/seal"))
    (let ((j (%parse-json-body body)))
      (if (not (and j (string? (hash-get j "bundle_id"))
                    (string? (hash-get j "path"))
                    (integer? (hash-get j "domain_tag"))))
        (%err-resp 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call cp .seal-bundle! (string->symbol (hash-get j "bundle_id"))
                             (hash-get j "path") (hash-get j "domain_tag"))))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/verify-seal"))
    (let ((j (%parse-json-body body)))
      (if (not (and j (string? (hash-get j "path"))))
        (%err-resp 400 'missing-path)
        (let-values (((ok? code res) (.call cp .verify-seal (hash-get j "path"))))
          (if ok? (%ok-resp code res) (%err-resp code res))))))
   ((and (equal? method "POST") (equal? path "/v1/adapters/resolve"))
    (let ((j (%parse-json-body body)))
      (if (not (and j (string? (hash-get j "model"))
                    (integer? (hash-get j "domain_tag"))
                    (integer? (hash-get j "layer"))
                    (string? (hash-get j "target_module"))))
        (%err-resp 400 'missing-required-fields)
        (let-values (((ok? code base-or-rsn dids)
                      (.call cp .resolve-model-deltas
                             (hash-get j "model") (hash-get j "domain_tag")
                             (hash-get j "layer") (string->symbol (hash-get j "target_module")))))
          (if ok?
            (%ok-resp code (hash ("base_model" base-or-rsn)
                                 ("delta_ids"  (map symbol->string dids))))
            (%err-resp code base-or-rsn))))))
   (else
    (%err-resp 404 'route-not-found))))

(def (%status-reason (code : :fixnum)) => :string
  (cond ((= code 200) "OK")
        ((= code 400) "Bad Request")
        ((= code 403) "Forbidden")
        ((= code 404) "Not Found")
        ((= code 408) "Request Timeout")
        ((= code 409) "Conflict")
        ((= code 413) "Payload Too Large")
        ((= code 422) "Unprocessable Entity")
        (else "Internal Server Error")))

(def (%read-header-bytes conn (max-hdr : :fixnum))
  ;; Pure binary header read terminated by CRLFCRLF or LFLF (zero char/byte desync!).
  (let ((buf (make-u8vector max-hdr 0)))
    (let lp ((i 0))
      (if (fx>= i max-hdr)
        'too-large
        (let ((b (read-u8 conn)))
          (cond
           ((eof-object? b) (if (fx= i 0) #f (subu8vector buf 0 i)))
           (else
            (u8vector-set! buf i b)
            (let ((n (fx+ i 1)))
              (cond
               ((and (fx>= n 4)
                     (fx= (u8vector-ref buf (fx- n 4)) 13)
                     (fx= (u8vector-ref buf (fx- n 3)) 10)
                     (fx= (u8vector-ref buf (fx- n 2)) 13)
                     (fx= (u8vector-ref buf (fx- n 1)) 10))
                (subu8vector buf 0 (fx- n 4)))
               ((and (fx>= n 2)
                     (fx= (u8vector-ref buf (fx- n 2)) 10)
                     (fx= (u8vector-ref buf (fx- n 1)) 10))
                (subu8vector buf 0 (fx- n 2)))
               (else (lp n)))))))))))

(def (%read-exact-bytes conn (n : :fixnum)) => :u8vector
  (let ((buf (make-u8vector n 0)))
    (let lp ((off 0))
      (if (fx>= off n)
        buf
        (let ((got (read-subu8vector buf off n conn)))
          (if (or (not (integer? got)) (<= got 0))
            (subu8vector buf 0 off)
            (lp (fx+ off got))))))))

(def (%write-http-response! conn (code : :fixnum) (ctype : :string) (rbody : :string))
  (let* ((rb  (string->bytes rbody))
         (hb  (string->bytes
                (string-append
                  "HTTP/1.1 " (number->string code) " " (%status-reason code) "\r\n"
                  "Content-Type: " ctype "\r\n"
                  "Content-Length: " (number->string (u8vector-length rb)) "\r\n"
                  "Connection: close\r\n\r\n"))))
    (write-subu8vector hb 0 (u8vector-length hb) conn)
    (when (> (u8vector-length rb) 0)
      (write-subu8vector rb 0 (u8vector-length rb) conn))
    (force-output conn)))

(def (%handle-http-conn! cp conn (max-body : :fixnum) rtimeout extra-router)
  (with-catch void
    (lambda ()
      (unwind-protect
        (let ((timed-out? (box #f)))
          ;; Single absolute socket read deadline defeats both idle and trickle slowloris!
          (when (and (real? rtimeout) (> rtimeout 0))
            (input-port-timeout-set! conn rtimeout (lambda () (set-box! timed-out? #t) #f)))
          (let ((hb (%read-header-bytes conn +max-rest-header-bytes+)))
            (cond
             ((unbox timed-out?)
              (let-values (((c ct b) (%err-resp 408 'request-timeout)))
                (%write-http-response! conn c ct b)))
             ((eq? hb 'too-large)
              (let-values (((c ct b) (%err-resp 413 'header-too-large)))
                (%write-http-response! conn c ct b)))
             ((u8vector? hb)
              (let* ((hstr  (bytes->string hb))
                     (lines (map %trim-cr (%split-char hstr #\newline))))
                (when (pair? lines)
                  (let ((parts (%split-char (car lines) #\space)))
                    (when (>= (length parts) 2)
                      (let ((method (car parts))
                            (target (car (%split-char (cadr parts) #\?)))
                            (clen   0)
                            (bad-cl? #f))
                        (for-each
                          (lambda (th)
                            (let ((cp-idx (let lp ((i 0) (n (string-length th)))
                                            (cond ((fx>= i n) #f)
                                                  ((char=? (string-ref th i) #\:) i)
                                                  (else (lp (fx+ i 1) n))))))
                              (when cp-idx
                                (let ((kn (%ascii-downcase (substring th 0 cp-idx)))
                                      (kv (string-trim-both (substring th (+ cp-idx 1) (string-length th)))))
                                  (when (equal? kn "content-length")
                                    (let ((v (string->number kv)))
                                      (if (and (integer? v) (exact? v) (>= v 0))
                                        (set! clen v)
                                        (set! bad-cl? #t))))))))
                          (cdr lines))
                        (cond
                         (bad-cl?
                          (let-values (((c ct b) (%err-resp 400 'invalid-content-length)))
                            (%write-http-response! conn c ct b)))
                         ((> clen max-body)
                          (let-values (((c ct b) (%err-resp 413 'payload-too-large)))
                            (%write-http-response! conn c ct b)))
                         (else
                          (let ((raw (if (> clen 0) (%read-exact-bytes conn clen) #u8())))
                            (cond
                             ((unbox timed-out?)
                              (let-values (((c ct b) (%err-resp 408 'request-timeout)))
                                (%write-http-response! conn c ct b)))
                             ((< (u8vector-length raw) clen)
                              (let-values (((c ct b) (%err-resp 400 'truncated-body)))
                                (%write-http-response! conn c ct b)))
                             (else
                              (let* ((body (bytes->string raw))
                                     (ext  (and (procedure? extra-router)
                                                (call-with-values
                                                  (lambda () (extra-router method target body))
                                                  (lambda vals
                                                    (if (and (= (length vals) 3) (integer? (car vals)))
                                                      vals
                                                      #f))))))
                                (if ext
                                  (%write-http-response! conn (car ext) (cadr ext) (caddr ext))
                                  (let-values (((code ctype rbody)
                                                (dispatch-delta-strata-route cp method target body)))
                                    (%write-http-response! conn code ctype rbody))))))))))))))))))
        (with-catch void (lambda () (close-port conn)))))))

(def (%trim-cr (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (> n 0) (char=? (string-ref s (- n 1)) #\return))
      (substring s 0 (- n 1))
      s)))

(def (%ascii-downcase (s : :string)) => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0))
      (when (fx< i n)
        (string-set! out i (char-downcase (string-ref s i)))
        (lp (fx+ i 1))))
    out))

(def (string-trim-both (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0))
               (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n))
               (if (and (fx> j lo) (char-whitespace? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (substring s lo hi)))

;; Launch ephemeral `127.0.0.1:0` HTTP/1.1 loopback control-plane server.
;; Pure byte-framed header/body reader with exact UTF-8 decoding, `413` cap,
;; and fail-closed `408 Request Timeout` slowloris deadline.
;; Optional `extra-router` `(lambda (method path body) -> (values code ctype body) | #f)`.
;; Returns handle vector `#(srv-port port-num stop-box accept-thread)`.
(def (start-delta-strata-loopback-server! cp (port : :fixnum := 0)
                                          max-body-bytes: (max-body +max-rest-body-bytes+)
                                          read-timeout-sec: (rtimeout +default-rest-read-timeout-sec+)
                                          extra-router: (extra-router #f))
  (let* ((srv   (open-tcp-server (list server-address: "127.0.0.1"
                                       port-number: port
                                       reuse-address: #t)))
         (pnum  (socket-info-port-number (tcp-server-socket-info srv)))
         (stopb (box #f))
         (thr   (thread-start!
                  (make-thread
                    (lambda ()
                      (let lp ()
                        (unless (unbox stopb)
                          (let ((conn (with-catch (lambda (_) #f) (lambda () (read srv)))))
                            (when (and conn (not (eof-object? conn)) (not (unbox stopb)))
                              (thread-start!
                                (make-thread
                                  (lambda () (%handle-http-conn! cp conn max-body rtimeout extra-router))))
                              (lp))))))
                    'delta-strata-rest-accept))))
    (vector srv pnum stopb thr)))

(def (stop-delta-strata-loopback-server! handle)
  (let ((srv   (vector-ref handle 0))
        (stopb (vector-ref handle 2)))
    (set-box! stopb #t)
    (with-catch void (lambda () (close-port srv)))
    (void)))
