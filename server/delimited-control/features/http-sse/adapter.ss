;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Runtime-to-HTTP Feature Adapter for `Server.DelimitedControl`
;;; (`server/delimited-control/features/http-sse/adapter.ss`).
;;;
;;; Architectural Responsibility Boundary:
;;;   Keeps `server/delimited-control/http-sse.ss` and `server/delimited-control/serve.ss`
;;;   pure HTTP/SSE server transport, entrypoint, and dispatch (ZERO direct
;;;   `:tao3k/kontinuum/runtime/*` imports across all eight HTTP server core modules).
;;;   All thin runtime bridges — `EpistemicEngine.` POO base inheritance, runtime
;;;   admission verdicts, remote full-warm RPC, dynamic-config bootstrap, worker-pipe
;;;   arm byte, and lazy GGUF tokenizer lifecycle — are isolated cleanly inside this
;;;   feature module.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-box-take!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?)
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 bootstrap-serve-dynamic-config! active-serve-model-profile-ids)
        (only-in :tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/prefix-lifecycle
                 +worker-pipe-arm-byte+)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
                 remote-moe-full-warm!))

(export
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

(def (delimited-http-warm-remote-model! client slot)
  (remote-moe-full-warm! client slot))

(def +delimited-serve-worker-pipe-arm-byte+ +worker-pipe-arm-byte+)

(def (delimited-serve-bootstrap-dynamic-config! config-dir)
  (bootstrap-serve-dynamic-config! config-dir))

(def (delimited-serve-active-model-profile-ids)
  (active-serve-model-profile-ids))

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
