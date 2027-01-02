;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Object for `(delimited-control +http-sse)`
;;; (`server/http-plane/features/delimited-gateway/features/http-sse/objects.ss`).
;;;
;;; The Yuanxu Feature ITSELF is the integration boundary between the pure
;;; HTTP/SSE server transport (`http-sse.ss`, `serve.ss`, `chat-session-orchestrator.ss`)
;;; and runtime capabilities — ZERO extra `adapter.ss` stacking layer.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-box-take!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly)
        (rename-in :tao3k/kontinuum/runtime/config/features/governed-reload/interface
                   (Feature ConfigGovernedReloadFeature))
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/prefix-lifecycle
                 +worker-pipe-arm-byte+)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
                 remote-moe-full-warm!))

(export
  FeatureExports
  EnableFeature
  HttpSseRuntimeFeatures.
  IdwrOpenAiSseGatewayBase.
  idwr-openai-sse-admitted?
  idwr-sse-disconnect-abort-admitted?
  idwr-multiclient-serving-admitted?
  idwr-http-tool-loop-admitted?
  idwr-http-resilient-search-admitted?
  idwr-http-chat-resilience-admitted?
  delimited-http-warm-remote-model!
  +delimited-serve-worker-pipe-arm-byte+
  delimited-serve-bootstrap-dynamic-config!
  delimited-serve-active-model-profile-ids
  delimited-serve-make-lazy-gguf-tokenizer)

(def-feature-assembly HttpSseRuntimeFeatures.
  base: (.o (role := 'delimited-control-http-sse))
  enable:
    ((governed-reload ConfigGovernedReloadFeature #t)))

(.def (IdwrOpenAiSseGatewayBase. self [EpistemicEngine.])
  engine-id: 'idwr-openai-sse-gateway
  role:      'openai-sse-http-gateway)

(def (idwr-openai-sse-admitted? h200 m200 s200 chunks done-ok barrier-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-openai-sse-admitted
         h200 m200 s200 chunks done-ok barrier-ok max-ab coord-gpu nan)))

(def (idwr-sse-disconnect-abort-admitted? req-toks sent-before abort-trig saved-toks
                                          healthy-after max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-sse-disconn-abort-admitted
         req-toks sent-before abort-trig saved-toks healthy-after max-ab coord-gpu nan)))

(def (idwr-multiclient-serving-admitted? conc-clients comp-clients max-inflight
                                         nonstream-ok fork-ok hib-res-ok
                                         max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-multiclient-serving-admitted
         conc-clients comp-clients max-inflight nonstream-ok fork-ok hib-res-ok
         max-ab coord-gpu nan)))

(def (idwr-http-tool-loop-admitted? pre-chunks park-ab park-reclaim tool-ok
                                    post-chunks done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-tool-loop-admitted
         pre-chunks park-ab park-reclaim tool-ok post-chunks done-ok
         max-ab coord-gpu nan)))

(def (idwr-http-resilient-search-admitted? explored pruned saved sigkill-rec
                                           zero-500 done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-resilient-search-admitted
         explored pruned saved sigkill-rec zero-500 done-ok
         max-ab coord-gpu nan)))

(def (idwr-http-chat-resilience-admitted? sigkill-rec zero-500 chunks done-ok
                                          tel-200 tel-heal max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-chat-resilience-admitted
         sigkill-rec zero-500 chunks done-ok tel-200 tel-heal
         max-ab coord-gpu nan)))

(def (delimited-http-warm-remote-model! client slot async?: (async? #f))
  (remote-moe-full-warm! client slot async?: async?))

(def +delimited-serve-worker-pipe-arm-byte+ +worker-pipe-arm-byte+)

(def (delimited-serve-bootstrap-dynamic-config! config-dir)
  ((.@ (.@ HttpSseRuntimeFeatures. governed-reload) bootstrap-serve-config!) config-dir))

(def (delimited-serve-active-model-profile-ids)
  ((.@ (.@ HttpSseRuntimeFeatures. governed-reload) active-model-profile-ids)))

(def (delimited-serve-make-lazy-gguf-tokenizer path)
  (let ((tok-box (make-atomic-box #f)))
    (values
      (lambda ()
        (atomic-box-get-or-init!
          tok-box
          (lambda ()
            (unless (and (string? path) (host-storage-file-exists? path))
              (error "delimited-serve: lazy tokenizer GGUF unavailable" path))
            (open-gguf-bpe-tokenizer path))
          gguf-tok-close!))
      (lambda ()
        (let ((t (atomic-box-take! tok-box)))
          (when t
            (gguf-tok-close! t)))))))

(def FeatureExports
  (.o (feature := 'http-sse)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-35")
      (summary := "OpenAI-compatible HTTP/1.1 + SSE streaming gateway backed by delimited continuations")
      (gateway-base := IdwrOpenAiSseGatewayBase.)
      (warm-remote-model! := delimited-http-warm-remote-model!)
      (worker-pipe-arm-byte := +delimited-serve-worker-pipe-arm-byte+)
      (bootstrap-dynamic-config! := delimited-serve-bootstrap-dynamic-config!)
      (active-model-profile-ids := delimited-serve-active-model-profile-ids)
      (make-lazy-gguf-tokenizer := delimited-serve-make-lazy-gguf-tokenizer)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (http-sse := FeatureExports)))
