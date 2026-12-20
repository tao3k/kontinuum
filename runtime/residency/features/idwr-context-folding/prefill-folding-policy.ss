;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
;;;
;;; Context-Folding & Prefill Governance Feature-Owned POO Policy & L1
;;; `json-proto` Spec for Zero-Swap `max-seq` Sizing, Star-Topology Chunking,
;;; IDF Tail-Query Focus, KV Ring Bounds, OOPP Ticket Caps, and Coordinator Liveness.
;;;
;;; Formally verified in `dev/proofs/lean/ChatContextAndPrefillSafety.lean`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  +lcp-default-max-seq-high-ram-mib+
  +lcp-default-max-seq-high-cap+
  +lcp-default-max-seq-low-cap+
  +lcp-max-physical-kv-ring-cap+
  +lcp-default-logical-context-max-tokens+
  +lcp-default-focal-budget-pct+
  +lcp-default-oversized-fold-toks+
  +lcp-default-max-l3-seeds+
  +lcp-default-max-focal-org-toks+
  +lcp-default-plain-chunk-chars+
  +lcp-default-query-tail-chars+
  +lcp-default-idf-max-df-pct+
  +lcp-default-max-contiguous-l1-stubs+
  +lcp-default-oopp-hook-ticket-cap+
  chat-context-policy-spec-bounds-valid?
  chat-context-resolve-max-seq
  chat-context-multiquant-ind-supported?
  chat-context-plain-chunk-star-topology-admissible?
  chat-context-idf-term-weight
  chat-context-continue-encoded-cap
  chat-context-coordinator-metadata-nonblocking?
  chat-context-kmsl-stamp-fresh?
  chat-context-oopp-hook-peak-tickets
  chat-context-oopp-hook-tickets-bounded?
  chat-context-stub-coalesce-bounded?
  chat-context-multiturn-kv-reuse-admissible?
  chat-context-post-fold-tokens-within-ring?
  PrefillFoldingContract
  PrefillFoldingPolicy.
  ChatContextPrefillContract
  ChatContextPrefillSpec.
  validate-chat-context-prefill-spec!)

(declare (block) (standard-bindings) (extended-bindings))

(def +lcp-default-max-seq-high-ram-mib+         10240)
(def +lcp-default-max-seq-high-cap+             32768)
(def +lcp-default-max-seq-low-cap+              8192)
(def +lcp-max-physical-kv-ring-cap+             131072)
(def +lcp-default-logical-context-max-tokens+   10000000)
(def +lcp-default-focal-budget-pct+       70)
(def +lcp-default-oversized-fold-toks+    640)
(def +lcp-default-max-l3-seeds+           3)
(def +lcp-default-max-focal-org-toks+     1200)
(def +lcp-default-plain-chunk-chars+      900)
(def +lcp-default-query-tail-chars+       512)
(def +lcp-default-idf-max-df-pct+         50)
(def +lcp-default-max-contiguous-l1-stubs+ 2)
(def +lcp-default-oopp-hook-ticket-cap+   256)

(def (chat-context-policy-spec-bounds-valid?
       (high-ram-mib : :fixnum) (high-cap : :fixnum) (low-cap : :fixnum)
       (focal-pct : :fixnum) (fold-thresh : :fixnum) (max-seeds : :fixnum)
       (max-focal-org : :fixnum) (chunk-chars : :fixnum) (tail-chars : :fixnum)
       (coord-needs-worker? : :boolean) (star-only? : :boolean) (idf-max-df-pct : :fixnum)
       (max-contig-stubs : :fixnum := +lcp-default-max-contiguous-l1-stubs+)
       (ticket-cap : :fixnum := +lcp-default-oopp-hook-ticket-cap+)
       (reap-per-layer? : :boolean := #t)) => :boolean
  (and (fx>= high-ram-mib 8192) (fx<= high-ram-mib 24576)
       (fx>= low-cap 2048) (fx<= low-cap +lcp-max-physical-kv-ring-cap+)
       (fx>= high-cap low-cap) (fx<= high-cap +lcp-max-physical-kv-ring-cap+)
       (fx>= focal-pct 50) (fx<= focal-pct 80)
       (fx>= fold-thresh 256) (fx<= fold-thresh 1024)
       (fx>= max-seeds 1) (fx<= max-seeds 5)
       (fx>= max-focal-org 512) (fx<= max-focal-org 2048)
       (fx>= chunk-chars 400) (fx<= chunk-chars 1600)
       (fx>= tail-chars 128) (fx<= tail-chars 1024)
       (not coord-needs-worker?)
       star-only?
       (fx>= idf-max-df-pct 25) (fx<= idf-max-df-pct 60)
       (fx>= max-contig-stubs 1) (fx<= max-contig-stubs 4)
       (fx>= ticket-cap 32) (fx<= ticket-cap 1024)
       reap-per-layer?))

(def (chat-context-resolve-max-seq
       (avail-ram-mib : :fixnum)
       (high-ram-mib : :fixnum := +lcp-default-max-seq-high-ram-mib+)
       (high-cap : :fixnum := +lcp-default-max-seq-high-cap+)
       (low-cap : :fixnum := +lcp-default-max-seq-low-cap+)) => :fixnum
  (let* ((hi (fxmin +lcp-max-physical-kv-ring-cap+ (fxmax 2048 high-cap)))
         (lo (fxmin hi (fxmax 2048 low-cap))))
    (if (fx>= avail-ram-mib high-ram-mib) hi lo)))

(def (chat-context-multiquant-ind-supported?
       (gu-ggml-type : :fixnum) (dn-ggml-type : :fixnum)) => :boolean
  (and (or (fx= gu-ggml-type 2) (fx= gu-ggml-type 12))
       (or (fx= dn-ggml-type 2) (fx= dn-ggml-type 6) (fx= dn-ggml-type 8))))

(def (chat-context-plain-chunk-star-topology-admissible?
       (n-chunks : :fixnum) (max-after-chain-depth : :fixnum)) => :boolean
  (and (fx>= n-chunks 1) (fx<= max-after-chain-depth 1)))

(def (chat-context-idf-term-weight
       (doc-freq : :fixnum) (n-sections : :fixnum) (term-len : :fixnum)
       (max-df-pct : :fixnum := +lcp-default-idf-max-df-pct+)) => :fixnum
  (if (or (fx<= doc-freq 0) (fx<= n-sections 0))
    0
    (if (and (fx>= n-sections 3)
             (fx> (fx* doc-freq 100) (fx* n-sections max-df-pct)))
      0
      (let ((base (fxquotient 100 doc-freq)))
        (if (fx>= term-len 6) (fx* base 2) base)))))

(def (chat-context-continue-encoded-cap (max-seq : :fixnum)) => :fixnum
  (fxmax 64 (fx- max-seq 64)))

(def (chat-context-coordinator-metadata-nonblocking?
       (requires-worker? : :boolean) (worker-ready? : :boolean)) => :boolean
  (not requires-worker?))

(def (chat-context-kmsl-stamp-fresh?
       (cached-mtime : :fixnum) (source-mtime : :fixnum) (compiled-mtime : :fixnum)) => :boolean
  (and (fx>= cached-mtime source-mtime) (fx>= cached-mtime compiled-mtime)))

(def (chat-context-oopp-hook-peak-tickets
       (n-layers : :fixnum) (n-chunks : :fixnum) (reap-per-layer? : :boolean)) => :fixnum
  (if (or (fx<= n-layers 0) (fx<= n-chunks 0))
    0
    (if reap-per-layer? 3 (fx* n-chunks (fxmax 1 (fx- (fx* 2 n-layers) 1))))))

(def (chat-context-oopp-hook-tickets-bounded?
       (n-layers : :fixnum) (n-chunks : :fixnum) (reap-per-layer? : :boolean)
       (ticket-cap : :fixnum := +lcp-default-oopp-hook-ticket-cap+)) => :boolean
  (fx<= (chat-context-oopp-hook-peak-tickets n-layers n-chunks reap-per-layer?) ticket-cap))

(def (chat-context-stub-coalesce-bounded?
       (emitted-stubs : :fixnum) (max-l3-seeds : :fixnum)
       (max-contig : :fixnum := +lcp-default-max-contiguous-l1-stubs+)) => :boolean
  (fx<= emitted-stubs (fx* (fx+ max-l3-seeds 2) (fxmax 1 max-contig))))

(def (chat-context-multiturn-kv-reuse-admissible?
       (oopp-compacted? : :boolean) (n-pids : :fixnum) (max-seq : :fixnum)) => :boolean
  (and (not oopp-compacted?)
       (fx> n-pids 1)
       (fx<= n-pids (chat-context-continue-encoded-cap max-seq))))

(def (chat-context-post-fold-tokens-within-ring?
       (encoded-toks : :fixnum) (max-seq : :fixnum)) => :boolean
  (and (fx> encoded-toks 0)
       (fx<= encoded-toks (chat-context-continue-encoded-cap max-seq))))

;; ── Feature-Owned L1 `json-proto` Contract & Composable POO Policy ──────────

(def PrefillFoldingContract
  (ProtoRecord
    (list
      (list 'policy-id                          ProtoSymbol  'chat-context-prefill)
      (list 'max-seq-high-ram-mib               ProtoInteger +lcp-default-max-seq-high-ram-mib+)
      (list 'max-seq-high-cap                   ProtoInteger +lcp-default-max-seq-high-cap+)
      (list 'max-seq-low-cap                    ProtoInteger +lcp-default-max-seq-low-cap+)
      (list 'focal-budget-pct                   ProtoInteger +lcp-default-focal-budget-pct+)
      (list 'oversized-turn-fold-threshold-toks ProtoInteger +lcp-default-oversized-fold-toks+)
      (list 'max-l3-seed-sections               ProtoInteger +lcp-default-max-l3-seeds+)
      (list 'max-focal-org-toks                 ProtoInteger +lcp-default-max-focal-org-toks+)
      (list 'plain-chunk-chars                  ProtoInteger +lcp-default-plain-chunk-chars+)
      (list 'query-tail-window-chars            ProtoInteger +lcp-default-query-tail-chars+)
      (list 'coordinator-models-requires-worker ProtoBool    #f)
      (list 'plain-chunk-star-topology-only     ProtoBool    #t)
      (list 'idf-boilerplate-max-df-pct         ProtoInteger +lcp-default-idf-max-df-pct+)
      (list 'max-contiguous-l1-stubs            ProtoInteger +lcp-default-max-contiguous-l1-stubs+)
      (list 'oopp-hook-ticket-cap               ProtoInteger +lcp-default-oopp-hook-ticket-cap+)
      (list 'require-per-layer-ticket-reap      ProtoBool    #t))))

(def ChatContextPrefillContract PrefillFoldingContract)

(def (validate-chat-context-prefill-spec! spec)
  (let ((hi-ram  (:- (.@ spec max-seq-high-ram-mib) :fixnum))
        (hi-cap  (:- (.@ spec max-seq-high-cap) :fixnum))
        (lo-cap  (:- (.@ spec max-seq-low-cap) :fixnum))
        (fpct    (:- (.@ spec focal-budget-pct) :fixnum))
        (fthr    (:- (.@ spec oversized-turn-fold-threshold-toks) :fixnum))
        (mseeds  (:- (.@ spec max-l3-seed-sections) :fixnum))
        (mforgs  (:- (.@ spec max-focal-org-toks) :fixnum))
        (cchars  (:- (.@ spec plain-chunk-chars) :fixnum))
        (tchars  (:- (.@ spec query-tail-window-chars) :fixnum))
        (cnw?    (and (.@ spec coordinator-models-requires-worker) #t))
        (star?   (and (.@ spec plain-chunk-star-topology-only) #t))
        (idf-pct (:- (.@ spec idf-boilerplate-max-df-pct) :fixnum))
        (mstubs  (:- (.@ spec max-contiguous-l1-stubs) :fixnum))
        (tcap    (:- (.@ spec oopp-hook-ticket-cap) :fixnum))
        (reap?   (and (.@ spec require-per-layer-ticket-reap) #t)))
    (unless (chat-context-policy-spec-bounds-valid?
              hi-ram hi-cap lo-cap fpct fthr mseeds mforgs cchars tchars cnw? star? idf-pct
              mstubs tcap reap?)
      (error "PrefillFoldingContract violation"
             hi-ram hi-cap lo-cap fpct fthr mseeds mforgs cchars tchars cnw? star? idf-pct
             mstubs tcap reap?))
    spec))

(def PrefillFoldingDefaultJson
  (json-proto PrefillFoldingContract "./specs/prefill-folding-default.json"))

(.def (PrefillFoldingPolicy. self [PrefillFoldingDefaultJson])
  feature-name: 'idwr-context-folding/prefill-folding-policy
  .resolve-max-seq:
    (lambda (avail-ram-mib)
      (chat-context-resolve-max-seq
        avail-ram-mib
        (:- (.@ self max-seq-high-ram-mib) :fixnum)
        (:- (.@ self max-seq-high-cap) :fixnum)
        (:- (.@ self max-seq-low-cap) :fixnum)))
  .multiturn-kv-reuse-admissible?: chat-context-multiturn-kv-reuse-admissible?
  .to-json:                        (lambda () (proto->json-hash PrefillFoldingContract self))
  .extend:                         (lambda (layer) (proto-compose layer self)))

(def ChatContextPrefillSpec. PrefillFoldingPolicy.)
(force-object PrefillFoldingPolicy.)
(validate-chat-context-prefill-spec! PrefillFoldingPolicy.)
