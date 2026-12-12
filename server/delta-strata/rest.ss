;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Online Multi-Tenant PEFT Delta-Strata REST Control Plane
;;; (`server/delta-strata/rest.ss`, ADR-0099 x Server.scheduler-plane +delta-strata).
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

(import (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/encoding/json
        :clan/poo/object
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/delta-strata-fingerprint
        :tao3k/kontinuum/runtime/residency/policy-merkle-prefix
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/delta-strata/http-framing)

(export +max-rest-header-bytes+
        +max-rest-body-bytes+
        +default-rest-read-timeout-sec+
        +default-rest-max-conns+
        loopback-server-stats
        parse-adapted-model-spec
        DeltaStrataControlPlaneProto.
        make-delta-strata-control-plane
        dispatch-delta-strata-route
        start-delta-strata-loopback-server!
        stop-delta-strata-loopback-server!)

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
        (bundles-ht     (make-hash-table-eq))   ;; bundle-sym -> bundle-obj
        (bundle-fp-ht   (make-hash-table-eq))   ;; bundle-sym -> cached FNV-64 hex (O(1) post-load!)
        (bundle-lsig-ht (make-hash-table-eq))   ;; bundle-sym -> cached `#(pre layer-ht lm-head)`
        (retired-ht     (make-hash-table-eq))   ;; delta-id-sym -> retire-epoch
        (epoch-b        (box 1))
        (fp-comp-b      (box 0))
        (fp-hits-b      (box 0))
        (mtx            (make-completion-fifo-gate 'delta-strata-cp)))
    (def (with-lock thunk)
      (with-completion-fifo-gate mtx (thunk)))
    (def (cache-bundle-fp! bid bdl)
      (let ((dig  (bundle-content-fnv64 bdl))
            (lsig (bundle-layer-sigs bdl)))
        (hash-put! bundle-fp-ht bid dig)
        (hash-put! bundle-lsig-ht bid lsig)
        (set-box! fp-comp-b (+ (unbox fp-comp-b) 1))
        dig))
    (def (lookup-bundle-fp! bid bdl)
      (let ((hit (hash-get bundle-fp-ht bid)))
        (if hit
          (begin
            (set-box! fp-hits-b (+ (unbox fp-hits-b) 1))
            hit)
          (cache-bundle-fp! bid bdl))))
    (def (lookup-bundle-lsig! bid bdl)
      (let ((hit (hash-get bundle-lsig-ht bid)))
        (if hit
          (begin
            (set-box! fp-hits-b (+ (unbox fp-hits-b) 1))
            hit)
          (begin
            (cache-bundle-fp! bid bdl)
            (hash-get bundle-lsig-ht bid)))))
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
        .norm-cap-bps: (lambda () ncap-bps)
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
                        (let ((cfp (cache-bundle-fp! bid bdl)))
                          (set-box! epoch-b (+ (unbox epoch-b) 1))
                          (values #t 200
                                  (hash ("bundle" (.call bdl .summary))
                                        ("content_fnv64" cfp)
                                        ("active_bank" bk-or-rsn)
                                        ("epoch" (unbox epoch-b)))))))))))))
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
                            (hash-remove! bundle-fp-ht old-bid)
                            (hash-remove! bundle-lsig-ht old-bid)
                            (let lp ((xs new-ds) (last-bk 0))
                              (if (null? xs)
                                (let* ((sealed (make-peft-adapter-bundle
                                                 new-bid dtag new-ds
                                                 default-rank: (.@ new-bdl-or-rsn default-rank)
                                                 default-alpha: (.@ new-bdl-or-rsn default-alpha)
                                                 total-bytes: (.@ new-bdl-or-rsn total-bytes)
                                                 active-bank: last-bk))
                                       (cfp (cache-bundle-fp! new-bid sealed)))
                                  (hash-put! bundles-ht new-bid sealed)
                                  (set-box! epoch-b (+ (max (unbox epoch-b) rep) 1))
                                  (values #t 200
                                          (hash ("swapped_from"  (symbol->string old-bid))
                                                ("bundle"        (.call sealed .summary))
                                                ("content_fnv64" cfp)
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
                                          ("policy_seal"  (fnv64-hex (fnv64-string payload))))))
                          (let* ((bid (car xs))
                                 (bdl (hash-get bundles-ht bid)))
                            (cond
                             ((not bdl) (values #f 404 'adapter-not-found))
                             ((not (= (.@ bdl domain-tag) req-domain))
                              (values #f 403 'cross-tenant-denied))
                             (else
                              (lp (cdr xs)
                                  (cons (hash ("bundle_id"     (symbol->string bid))
                                              ("content_fnv64" (lookup-bundle-fp! bid bdl))
                                              ("total_norm_bps" (.@ bdl total-norm-bps)))
                                        acc)))))))))))))
        .layer-prefix-fingerprints:
          ;; Cached O(1)-weight-hash causal cumulative prefix policy seals for layers
          ;; `0..n-layers-1`. Upper-layer-only and `lm_head`-only LoRAs produce identical
          ;; `layer_prefix_seals` on untouched shallow layers while strictly isolating
          ;; divergent layers (including 1-ULP weight-only swaps!).
          ;; When `sublayer-kv-split?: #t`, splits pre-KV vs post-KV (`o_proj`/`MLP`)
          ;; deltas so post-KV-only LoRAs at layer `L` also share layer `L`'s KV/GDN cache.
          (lambda ((model-spec : :string) (req-domain : :integer) (n-layers : :fixnum)
                   sublayer-kv-split?: (sublayer? #f))
            (with-lock
              (lambda ()
                (cond
                 ((<= req-domain 0)
                  (values #f 403 'invalid-domain-tag))
                 ((or (not (fixnum? n-layers)) (fx< n-layers 1) (fx> n-layers 256))
                  (values #f 400 'invalid-n-layers))
                 (else
                  (let-values (((pok? base bids) (parse-adapted-model-spec model-spec)))
                    (if (not pok?)
                      (values #f 400 'invalid-model-spec)
                      (let ((pre-all  '())
                            (lm-all   '())
                            (comb-ht  (make-hash-table-eq))
                            (prekv-ht (make-hash-table-eq))
                            (pstkv-ht (make-hash-table-eq))
                            (post-cnt 0))
                        (let lp ((xs bids) (bseals '()))
                          (if (null? xs)
                            (let* ((ordered (reverse bseals))
                                   (payload (apply string-append
                                                   (cons (string-append "pol-v1|" base "|"
                                                                        (number->string req-domain))
                                                         (map (lambda (e)
                                                                (string-append ";" (hash-get e "bundle_id")
                                                                               "=" (hash-get e "content_fnv64")))
                                                              ordered))))
                                   (list-lyrs (lambda (ht)
                                                (let slp ((l 0) (acc '()))
                                                  (if (fx>= l n-layers)
                                                    (reverse acc)
                                                    (slp (fx+ l 1)
                                                         (if (hash-key? ht l) (cons l acc) acc))))))
                                   (act-lyrs  (list-lyrs comb-ht))
                                   (full-seal (fnv64-hex (fnv64-string payload))))
                              (if sublayer?
                                (let-values (((kv-vec ex-vec pre-seal lm-seal)
                                              (compute-sublayer-causal-prefix-seals
                                                base req-domain pre-all prekv-ht pstkv-ht lm-all n-layers)))
                                  (values #t 200
                                          (hash ("base_model"                base)
                                                ("model_spec"                model-spec)
                                                ("domain_tag"                req-domain)
                                                ("n_layers"                  n-layers)
                                                ("sublayer_kv_split"         #t)
                                                ("layer_prefix_seals"        kv-vec)
                                                ("layer_exit_seals"          ex-vec)
                                                ("pre_backbone_seal"         pre-seal)
                                                ("lm_head_seal"              lm-seal)
                                                ("full_policy_seal"          full-seal)
                                                ("active_delta_layers"       act-lyrs)
                                                ("active_pre_kv_layers"      (list-lyrs prekv-ht))
                                                ("active_post_kv_layers"     (list-lyrs pstkv-ht))
                                                ("post_backbone_delta_count" post-cnt)
                                                ("bundle_seals"              ordered))))
                                (let-values (((pvec pre-seal lm-seal)
                                              (compute-layer-causal-prefix-seals
                                                base req-domain pre-all comb-ht lm-all n-layers)))
                                  (values #t 200
                                          (hash ("base_model"                base)
                                                ("model_spec"                model-spec)
                                                ("domain_tag"                req-domain)
                                                ("n_layers"                  n-layers)
                                                ("sublayer_kv_split"         #f)
                                                ("layer_prefix_seals"        pvec)
                                                ("pre_backbone_seal"         pre-seal)
                                                ("lm_head_seal"              lm-seal)
                                                ("full_policy_seal"          full-seal)
                                                ("active_delta_layers"       act-lyrs)
                                                ("post_backbone_delta_count" post-cnt)
                                                ("bundle_seals"              ordered))))))
                            (let* ((bid (car xs))
                                   (bdl (hash-get bundles-ht bid)))
                              (cond
                               ((not bdl) (values #f 404 'adapter-not-found))
                               ((not (= (.@ bdl domain-tag) req-domain))
                                (values #f 403 'cross-tenant-denied))
                               (else
                                (let* ((cfp   (lookup-bundle-fp! bid bdl))
                                       (lsig  (lookup-bundle-lsig! bid bdl))
                                       (bpre  (vector-ref lsig 0))
                                       (blht  (vector-ref lsig 1))
                                       (blm   (vector-ref lsig 2))
                                       (bpreh (vector-ref lsig 3))
                                       (bpsth (vector-ref lsig 4)))
                                  (set! pre-all (append pre-all bpre))
                                  (set! lm-all  (append lm-all blm))
                                  (for-each
                                    (lambda (lyr)
                                      (let ((ss (hash-get blht lyr)))
                                        (if (fx< lyr n-layers)
                                          (hash-put! comb-ht lyr
                                                     (append (or (hash-get comb-ht lyr) '()) ss))
                                          (set! post-cnt (fx+ post-cnt (length ss))))))
                                    (hash-keys blht))
                                  (for-each
                                    (lambda (lyr)
                                      (when (fx< lyr n-layers)
                                        (hash-put! prekv-ht lyr
                                                   (append (or (hash-get prekv-ht lyr) '())
                                                           (hash-get bpreh lyr)))))
                                    (hash-keys bpreh))
                                  (for-each
                                    (lambda (lyr)
                                      (when (fx< lyr n-layers)
                                        (hash-put! pstkv-ht lyr
                                                   (append (or (hash-get pstkv-ht lyr) '())
                                                           (hash-get bpsth lyr)))))
                                    (hash-keys bpsth))
                                  (lp (cdr xs)
                                      (cons (hash ("bundle_id"      (symbol->string bid))
                                                  ("content_fnv64"  cfp)
                                                  ("total_norm_bps" (.@ bdl total-norm-bps)))
                                            bseals))))))))))))))))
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
                  (hash ("delta_strata"              rs)
                        ("fingerprint_hash_computes" (unbox fp-comp-b))
                        ("fingerprint_cache_hits"    (unbox fp-hits-b)))))))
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
;; `server/delta-strata/http-framing.ss`.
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
