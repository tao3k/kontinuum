;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Runtime-to-HTTP Feature Adapter for `Server.DelimitedControl`
;;; (`server/delimited-control/features/http-sse/adapter.ss`).
;;;
;;; Architectural Responsibility Boundary:
;;;   Keeps `server/delimited-control/http-sse.ss` pure HTTP/SSE server transport
;;;   and dispatch (ZERO direct `:tao3k/kontinuum/runtime/*` imports across all
;;;   five HTTP server core modules). All thin runtime bridges — `EpistemicEngine.`
;;;   POO base inheritance, C/runtime admission verdicts, and remote full-warm RPC —
;;;   are isolated cleanly inside this feature module.

(import (only-in :clan/poo/object .def)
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
  delimited-http-warm-remote-model!)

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
