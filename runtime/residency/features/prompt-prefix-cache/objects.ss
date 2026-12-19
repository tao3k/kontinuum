;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +prompt-prefix-cache)`.

(import (only-in :clan/poo/object .o object?)
        "./cache.ss")

(export EmmuKvPromptPrefixCacheExports
        EnableEmmuKvPromptPrefixCache)

(def EmmuKvPromptPrefixCacheExports
  (.o (feature := 'emmu-kv-prompt-prefix-cache)
      (implementation := 'emmu-kv-cow-subblock-exact-prompt-prefix-cache)
      (library := 'tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/interface)
      (prompt-prefix-cache-iface := (make-prompt-prefix-cache-iface))
      (store-subblock-prompt-prefix! := store-subblock-prompt-prefix!)
      (lookup-subblock-prompt-prefix! := lookup-subblock-prompt-prefix!)
      (sweep-subblock-prompt-cache! := sweep-subblock-prompt-cache!)
      (subblock-prompt-cache-metrics := subblock-prompt-cache-metrics)))

(def (EnableEmmuKvPromptPrefixCache (inherited :~ object?))
  (.o (:: self inherited)
      (prompt-prefix-cache := EmmuKvPromptPrefixCacheExports)))
