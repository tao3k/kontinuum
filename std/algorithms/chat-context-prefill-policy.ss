;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/chat-context-prefill-policy
;;;
;;; Tier-1 Pure SSOT Policy & Anti-Regression Gates for Chat Context Folding,
;;; Zero-Swap `max-seq` Sizing, Multi-Quant Indirect Dispatch Coverage, Star-Topology
;;; Plain-Text Chunking, IDF Tail-Query Focus, and 0-MB-GPU Coordinator Metadata Liveness.
;;;
;;; Bound directly to `profiles/inference/specs/chat-context-prefill-default.json`
;;; (`profiles/inference/chat-context-prefill.ss`) and formally proved in
;;; `dev/proofs/lean/ChatContextAndPrefillSafety.lean` (Theorems `LCP-1..LCP-8`,
;;; `[RED-NEG-LCP-1..6]`). Strictly `STD_IMPORTS_HIGHER = 0`.

(export
  +lcp-default-max-seq-high-ram-mib+
  +lcp-default-max-seq-high-cap+
  +lcp-default-max-seq-low-cap+
  +lcp-default-focal-budget-pct+
  +lcp-default-oversized-fold-toks+
  +lcp-default-max-l3-seeds+
  +lcp-default-max-focal-org-toks+
  +lcp-default-plain-chunk-chars+
  +lcp-default-query-tail-chars+
  +lcp-default-idf-max-df-pct+
  chat-context-policy-spec-bounds-valid?
  chat-context-resolve-max-seq
  chat-context-multiquant-ind-supported?
  chat-context-plain-chunk-star-topology-admissible?
  chat-context-idf-term-weight
  chat-context-continue-encoded-cap
  chat-context-coordinator-metadata-nonblocking?
  chat-context-kmsl-stamp-fresh?)

(declare (block) (standard-bindings) (extended-bindings))

(def +lcp-default-max-seq-high-ram-mib+ 10240)
(def +lcp-default-max-seq-high-cap+     8192)
(def +lcp-default-max-seq-low-cap+      4096)
(def +lcp-default-focal-budget-pct+     70)
(def +lcp-default-oversized-fold-toks+  640)
(def +lcp-default-max-l3-seeds+         3)
(def +lcp-default-max-focal-org-toks+   1200)
(def +lcp-default-plain-chunk-chars+    900)
(def +lcp-default-query-tail-chars+     512)
(def +lcp-default-idf-max-df-pct+       50)

;; LCP-1: Validate declarative JSON-Prototype parameter bounds so misconfigured
;; profiles fail closed before serving starts (zero silent O(N) prefill blowup
;; or UMA swapout thrashing).
(def (chat-context-policy-spec-bounds-valid?
       (high-ram-mib : :fixnum)
       (high-cap : :fixnum)
       (low-cap : :fixnum)
       (focal-pct : :fixnum)
       (fold-thresh : :fixnum)
       (max-seeds : :fixnum)
       (max-focal-org : :fixnum)
       (chunk-chars : :fixnum)
       (tail-chars : :fixnum)
       (coord-needs-worker? : :boolean)
       (star-only? : :boolean)
       (idf-max-df-pct : :fixnum)) => :boolean
  (and (fx>= high-ram-mib 8192) (fx<= high-ram-mib 24576)
       (fx>= low-cap 2048) (fx<= low-cap 8192)
       (fx>= high-cap low-cap) (fx<= high-cap 8192)
       (fx>= focal-pct 50) (fx<= focal-pct 80)
       (fx>= fold-thresh 256) (fx<= fold-thresh 1024)
       (fx>= max-seeds 1) (fx<= max-seeds 5)
       (fx>= max-focal-org 512) (fx<= max-focal-org 2048)
       (fx>= chunk-chars 400) (fx<= chunk-chars 1600)
       (fx>= tail-chars 128) (fx<= tail-chars 1024)
       (not coord-needs-worker?)
       star-only?
       (fx>= idf-max-df-pct 25) (fx<= idf-max-df-pct 60)))

;; LCP-2: Zero-swap UMA-bounded `max-seq` selector (rejects >8192 under <24 GiB RAM
;; because `Runtime.InferenceContext` folds anything beyond 70% into scale-free `EMUU-KV`).
(def (chat-context-resolve-max-seq
       (avail-ram-mib : :fixnum)
       (high-ram-mib : :fixnum := +lcp-default-max-seq-high-ram-mib+)
       (high-cap : :fixnum := +lcp-default-max-seq-high-cap+)
       (low-cap : :fixnum := +lcp-default-max-seq-low-cap+)) => :fixnum
  (let* ((hi (fxmin 8192 (fxmax 2048 high-cap)))
         (lo (fxmin hi (fxmax 2048 low-cap))))
    (if (fx>= avail-ram-mib high-ram-mib) hi lo)))

;; LCP-3: Multi-Quant Single-CB GPU-Resident Indirect Dispatch coverage
;; (`Q4_0=2`, `Q4_K=12` gate/up × `Q4_0=2`, `Q5_0=6`, `Q8_0=8` down).
;; Refutes `Q4_0`-only gating (`[RED-NEG-LCP-1]`) that collapses `Q4_K_M` to 30 serial CBs/tok.
(def (chat-context-multiquant-ind-supported?
       (gu-ggml-type : :fixnum)
       (dn-ggml-type : :fixnum)) => :boolean
  (and (or (fx= gu-ggml-type 2) (fx= gu-ggml-type 12))
       (or (fx= dn-ggml-type 2) (fx= dn-ggml-type 6) (fx= dn-ggml-type 8))))

;; LCP-4: Plain-text auto-chunking MUST use star topology (0 transitive `:AFTER:` chain
;; between arbitrary chunks, `chain-depth <= 1`) so `OrgBabelGqlCompressor.` backward
;; closure never pulls all N chunks of a 10,000-word paste into `L3` (`[RED-NEG-LCP-2]`).
(def (chat-context-plain-chunk-star-topology-admissible?
       (n-chunks : :fixnum)
       (max-after-chain-depth : :fixnum)) => :boolean
  (and (fx>= n-chunks 1)
       (fx<= max-after-chain-depth 1)))

;; LCP-5: IDF rare-term weighting for focal section selection.
;; Terms appearing in > `max-df-pct`% of sections (when `n-sections >= 3`) are ubiquitous
;; boilerplate and MUST receive weight `0`, while unique focal terms (`df == 1`) receive
;; maximum weight `100` (`[RED-NEG-LCP-3]`).
(def (chat-context-idf-term-weight
       (doc-freq : :fixnum)
       (n-sections : :fixnum)
       (term-len : :fixnum)
       (max-df-pct : :fixnum := +lcp-default-idf-max-df-pct+)) => :fixnum
  (if (or (fx<= doc-freq 0) (fx<= n-sections 0))
    0
    (if (and (fx>= n-sections 3)
             (fx> (fx* doc-freq 100) (fx* n-sections max-df-pct)))
      0
      (let ((base (fxquotient 100 doc-freq)))
        (if (fx>= term-len 6) (fx* base 2) base)))))

;; LCP-6: Hard physical GPU KV ring bound for `model-session-continue-encoded-with-anchor!`
;; (`cap = max(64, max-seq - 64)`), preventing multi-turn HTTP 500 KV overflow (`[RED-NEG-LCP-5]`).
(def (chat-context-continue-encoded-cap (max-seq : :fixnum)) => :fixnum
  (fxmax 64 (fx- max-seq 64)))

;; LCP-7: 0-MB-GPU Coordinator metadata routes (`/health`, `/v1/models`) MUST NEVER wait
;; on GPU worker readiness (`worker-ready? = #f` still serves in <5ms, `[RED-NEG-LCP-6]`).
(def (chat-context-coordinator-metadata-nonblocking?
       (requires-worker? : :boolean)
       (worker-ready? : :boolean)) => :boolean
  (not requires-worker?))

;; LCP-8: `.kmsl` disk cache freshness requires the cached stamp to be `>=` BOTH the
;; source `.ss` stamp AND the compiled runtime module stamp (preventing an older live
;; worker process from poisoning `.cache/msl-emit/` with stale shaders).
(def (chat-context-kmsl-stamp-fresh?
       (cached-mtime : :fixnum)
       (source-mtime : :fixnum)
       (compiled-mtime : :fixnum)) => :boolean
  (and (fx>= cached-mtime source-mtime)
       (fx>= cached-mtime compiled-mtime)))
