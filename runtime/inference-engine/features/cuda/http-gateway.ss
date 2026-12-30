;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production Pure-Scheme `HostHttpServerCap.` OpenAI HTTP/SSE Gateway for
;;; `(inference-engine +cuda)` (`runtime/inference-engine/features/cuda/http-gateway.ss`).
;;;
;;; Exposes `/health` (live `"KCUD"` silicon telemetry + `s-tile-lang +cuda`
;;; physics firewall receipt + `LeanPoo.FFI` policy digest + `EMMU-KV` pool state),
;;; `/v1/models`, and `/v1/chat/completions` (real streaming `text/event-stream`
;;; SSE and JSON responses backed by `cuda-openai-serve-batch!` with `DRed` 409
;;; fail-closed epoch rejection). Runs identically on BOTH `PosixHostHttpServerCap.`
;;; (live TCP server) and `make-hermetic-host-http-server-capability` (PBT).
;;; Strictly ZERO C/FFI, ZERO raw sockets, ZERO raw mutexes, ZERO SKU hardcoding.

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Bad-Request Conflict Method-Not-Allowed
                 host-http-server-make-static-mux
                 host-http-server-make-quiet-log-sink
                 host-http-server-start!
                 host-http-server-stop!
                 host-http-request-method
                 host-http-request-read-body-utf8
                 host-http-response-write!)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.)
        (prefix-in "./silicon-probe.ss" probe.)
        (prefix-in "./nvrtc-certify.ss" nvrtc.)
        (prefix-in "./paged-emmu-kv.ss" pg.)
        (prefix-in "./multisess-batch-serve.ss" ms.)
        (prefix-in "./openai-serve-adapter.ss" oai.))

(export (struct-out cuda-http-gateway-cfg)
        cuda-http-make-router
        cuda-http-start-server!
        cuda-http-stop-server!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-http-gateway-cfg
  ((model-name     : :string)
   (caps           : :t)
   (stile-physics  : :t)
   (formal-cert    : :t)
   (mctx           : :t)
   (pfx-seq        : :t)
   (tok->piece     : :procedure)
   (default-tok    : :fixnum)
   (use-graph?     : :boolean)
   (serve-batch-fn : :procedure))
  transparent: #t final: #t)

(def %cuda-http-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%json-str-field obj key default)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (string? v) v default)))

(def (%json-int-field obj key default)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (cond ((fixnum? v) v)
          ((integer? v) (inexact->exact v))
          (else default))))

(def (%json-bool-field obj key default)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (boolean? v) v default)))

(def (%build-health-json (cfg : cuda-http-gateway-cfg)) => :string
  (let* ((caps (cuda-http-gateway-cfg-caps cfg))
         (phys (cuda-http-gateway-cfg-stile-physics cfg))
         (cert (cuda-http-gateway-cfg-formal-cert cfg))
         (mctx (cuda-http-gateway-cfg-mctx cfg))
         (kvp  (and mctx (ms.cuda-multisess-ctx-kv-pool mctx)))
         (cc-maj (if (probe.cuda-silicon-caps? caps) (probe.cuda-silicon-caps-cc-major caps) 0))
         (cc-min (if (probe.cuda-silicon-caps? caps) (probe.cuda-silicon-caps-cc-minor caps) 0))
         (sms    (if (probe.cuda-silicon-caps? caps) (probe.cuda-silicon-caps-sm-count caps) 0))
         (l2b    (if (probe.cuda-silicon-caps? caps) (probe.cuda-silicon-caps-l2-cache-bytes caps) (.@ phys l2-cache-bytes)))
         (vram   (if (probe.cuda-silicon-caps? caps) (probe.cuda-silicon-caps-vram-mib caps) 0))
         (pid    (symbol->string (.@ phys profile-id)))
         (hcap   (.@ phys high-occ-cta-sram-cap-bytes))
         (fadmit (if (cfp.cuda-profile-formal-cert? cert) (cfp.cuda-profile-formal-cert-admitted? cert) #f))
         (fdig   (if (cfp.cuda-profile-formal-cert? cert) (cfp.cuda-profile-formal-cert-policy-digest cert) "none"))
         (dred   (if kvp (pg.cuda-paged-kv-pool-active-epoch kvp) 1))
         (live   (if kvp (pg.cuda-paged-pool-live-pages kvp) 0))
         (free   (if kvp (pg.cuda-paged-pool-free-pages kvp) 0))
         (kvdt   (if kvp (symbol->string (pg.cuda-paged-kv-pool-kv-dtype kvp)) "fp32"))
         (max-s  (if mctx (ms.cuda-multisess-ctx-max-sessions mctx) 0))
         (gdn-st (cond ((and mctx (ms.cuda-multisess-ctx-q8-gdn? mctx)) "q8-emmu-store")
                       ((and mctx (ms.cuda-multisess-ctx-fp16-gdn? mctx)) "fp16-emmu-store")
                       (else "fp32-store")))
         (nce-ok (.@ stl.STileLangNoCEscapeContract. forbid-raw-vendor-tokens?))
         (ast-c  (.@ stl.STileLangNoCEscapeContract. legacy-cuda-ast-ceiling)))
    (string-append
      "{\"status\":\"ok\",\"backend\":\"cuda\",\"model\":\""
      (oai.cuda-openai-json-escape (cuda-http-gateway-cfg-model-name cfg))
      "\",\"silicon\":{\"cc_major\":" (number->string cc-maj)
      ",\"cc_minor\":" (number->string cc-min)
      ",\"sm_count\":" (number->string sms)
      ",\"l2_cache_bytes\":" (number->string l2b)
      ",\"vram_mib\":" (number->string vram)
      "},\"stile_firewall\":{\"profile_id\":\"" (oai.cuda-openai-json-escape pid)
      "\",\"high_occ_sram_cap_bytes\":" (number->string hcap)
      ",\"no_c_escape_enforced\":" (if nce-ok "true" "false")
      ",\"legacy_cuda_ast_ceiling\":" (number->string ast-c)
      "},\"formal_policy\":{\"admitted\":" (if fadmit "true" "false")
      ",\"digest\":\"" (oai.cuda-openai-json-escape fdig)
      "\"},\"emmu_kv\":{\"dred_epoch\":" (number->string dred)
      ",\"live_pages\":" (number->string live)
      ",\"free_pages\":" (number->string free)
      ",\"kv_dtype\":\"" kvdt "\""
      ",\"oopp_certified\":" (if (string=? kvdt "fp16") "true" "false")
      ",\"gdn_storage\":\"" gdn-st "\""
      ",\"max_sessions\":" (number->string max-s) "}}")))

(def (%build-models-json (cfg : cuda-http-gateway-cfg)) => :string
  (string-append
    "{\"object\":\"list\",\"data\":[{\"id\":\""
    (oai.cuda-openai-json-escape (cuda-http-gateway-cfg-model-name cfg))
    "\",\"object\":\"model\",\"owned_by\":\"kontinuum-cuda\"}]}"))

(def (%write-json! resp status (body : :string)) => :void
  (host-http-response-write!
    resp status
    '(("Content-Type" . "application/json; charset=utf-8")
      ("Cache-Control" . "no-store"))
    (string->utf8 body))
  (void))

(def (%write-sse! resp (chunks : :list)) => :void
  (host-http-response-write!
    resp OK
    '(("Content-Type" . "text/event-stream; charset=utf-8")
      ("Cache-Control" . "no-cache")
      ("Connection" . "keep-alive"))
    (string->utf8 (apply string-append chunks)))
  (void))

(def (cuda-http-make-router (cfg : cuda-http-gateway-cfg))
  (let ((req-seq 0))
    (def (handle-health req resp)
      (if (string=? (host-http-request-method req) "GET")
        (%write-json! resp OK (%build-health-json cfg))
        (%write-json! resp Method-Not-Allowed "{\"error\":\"method_not_allowed\"}")))

    (def (handle-models req resp)
      (if (string=? (host-http-request-method req) "GET")
        (%write-json! resp OK (%build-models-json cfg))
        (%write-json! resp Method-Not-Allowed "{\"error\":\"method_not_allowed\"}")))

    (def (handle-completions req resp)
      (if (not (string=? (host-http-request-method req) "POST"))
        (%write-json! resp Method-Not-Allowed "{\"error\":\"method_not_allowed\"}")
        (let* ((raw  (host-http-request-read-body-utf8 req))
               (obj  (with-catch (lambda (_e) #f)
                                 (lambda () (string->json raw %cuda-http-json-read-opts)))))
          (if (not (hash-table? obj))
            (%write-json! resp Bad-Request "{\"error\":\"invalid_json_body\"}")
            (let* ((_      (set! req-seq (fx+ req-seq 1)))
                   (rid    (%json-str-field obj "req_id" (string-append "chatcmpl-cuda-" (number->string req-seq))))
                   (mdl    (%json-str-field obj "model" (cuda-http-gateway-cfg-model-name cfg)))
                   (max-t  (max 1 (min 512 (%json-int-field obj "max_tokens" 16))))
                   (strm?  (%json-bool-field obj "stream" #f))
                   (tid    (%json-int-field obj "tenant_id" 1))
                   (kvp    (and (cuda-http-gateway-cfg-mctx cfg)
                                (ms.cuda-multisess-ctx-kv-pool (cuda-http-gateway-cfg-mctx cfg))))
                   (cur-ep (if kvp (pg.cuda-paged-kv-pool-active-epoch kvp) 1))
                   (ep     (%json-int-field obj "dred_epoch" cur-ep))
                   (ftok   (%json-int-field obj "first_tok" (cuda-http-gateway-cfg-default-tok cfg)))
                   (oreq   (oai.make-cuda-openai-req rid mdl tid ep ftok max-t #f #f))
                   (sfn    (cuda-http-gateway-cfg-serve-batch-fn cfg)))
              (let-values (((resps _wall _tel)
                            (sfn (cuda-http-gateway-cfg-mctx cfg)
                                 (cuda-http-gateway-cfg-pfx-seq cfg)
                                 (list oreq)
                                 (cuda-http-gateway-cfg-tok->piece cfg)
                                 use-graph?: (cuda-http-gateway-cfg-use-graph? cfg))))
                (let ((r (car resps)))
                  (cond
                    ((not (oai.cuda-openai-resp-accepted? r))
                     (%write-json! resp Conflict (oai.cuda-openai-resp-json-body r)))
                    (strm?
                     (%write-sse! resp (oai.cuda-openai-resp-sse-chunks r)))
                    (else
                     (%write-json! resp OK (oai.cuda-openai-resp-json-body r)))))))))))

    (host-http-server-make-static-mux
      (list (cons "/health"              handle-health)
            (cons "/v1/models"           handle-models)
            (cons "/v1/chat/completions" handle-completions)))))

(def (cuda-http-start-server! (addr : :string) (cfg : cuda-http-gateway-cfg))
  (let* ((mux  (cuda-http-make-router cfg))
         (sink (host-http-server-make-quiet-log-sink))
         (bind (if (and (fx>= (string-length addr) 5)
                        (or (string=? (substring addr 0 5) "inet4")
                            (string=? (substring addr 0 5) "inet6")))
                 addr
                 (string-append "inet4:" addr))))
    (host-http-server-start! mux: mux listen: (list bind) log: sink)))

(def (cuda-http-stop-server! srv) => :void
  (host-http-server-stop! srv)
  (void))
