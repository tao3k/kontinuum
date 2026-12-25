;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-context-folding)`.

(import (only-in :clan/poo/object .o .@ object?)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-serve-kv-ring-max-tokens
                 active-serve-kv-ring-low-ram-tokens)
        (only-in "./prefill-folding-policy.ss" chat-context-resolve-max-seq ChatContextPrefillSpec.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 current-structural-turn-envelope
                 ics-build-structural-turn-envelope)
        (only-in "./context-folding.ss" create-slot-emmu-org-gql-state slot-emmu-org-gql-close! slot-emmu-org-gql-prepare-turns! slot-emmu-org-gql-sync-anchors! slot-emmu-org-gql-focal-texts slot-emmu-org-gql-salient-archive-texts slot-emmu-org-gql-stats slot-emmu-strip-thinking-trace slot-emmu-encode-turns-wire))

(export IdwrContextFoldingExports
        EnableIdwrContextFolding)

(def (%resolve-max-seq-for-ram (avail-ram-mb : :fixnum)) => :fixnum
  (let ((hi-cap (active-serve-kv-ring-max-tokens
                  (:- (.@ ChatContextPrefillSpec. max-seq-high-cap) :fixnum)))
        (lo-cap (active-serve-kv-ring-low-ram-tokens
                  (:- (.@ ChatContextPrefillSpec. max-seq-low-cap) :fixnum))))
    (chat-context-resolve-max-seq
      avail-ram-mb
      (:- (.@ ChatContextPrefillSpec. max-seq-high-ram-mib) :fixnum)
      hi-cap
      lo-cap)))

(def IdwrContextFoldingExports
  (.o (feature := 'residency-idwr-context-folding)
      (implementation := 'residency-idwr-ics-org-babel-gql-emmu-context-folding)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-context-folding/interface)
      (create-state := create-slot-emmu-org-gql-state)
      (close! := slot-emmu-org-gql-close!)
      (prepare-turns! := slot-emmu-org-gql-prepare-turns!)
      (sync-anchors! := slot-emmu-org-gql-sync-anchors!)
      (focal-texts := slot-emmu-org-gql-focal-texts)
      (salient-archive-texts := slot-emmu-org-gql-salient-archive-texts)
      (stats := slot-emmu-org-gql-stats)
      (strip-thinking-trace := slot-emmu-strip-thinking-trace)
      (encode-turns-wire := slot-emmu-encode-turns-wire)
      (build-structural-envelope := ics-build-structural-turn-envelope)
      (current-structural-envelope := current-structural-turn-envelope)
      (resolve-max-seq := %resolve-max-seq-for-ram)))

(def (EnableIdwrContextFolding (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-context-folding := IdwrContextFoldingExports)))
