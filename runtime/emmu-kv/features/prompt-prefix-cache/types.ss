;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +prompt-prefix-cache)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PromptPrefixCacheIface)
  EmmuKvPromptPrefixCacheFeatureContract)

(interface PromptPrefixCacheIface
  (store! st req first-tok eos)
  (lookup! st req now)
  (lookup-extension! st req now)
  (sweep! force-all? now)
  (metrics))

(def EmmuKvPromptPrefixCacheFeatureContract
  (make-feature-scope-contract
    'emmu-kv/prompt-prefix-cache-feature
    'prompt-prefix-cache
    'emmu-kv-prompt-prefix-cache
    'emmu-kv-cow-subblock-exact-prompt-prefix-cache
    required-export-slot: 'prompt-prefix-cache-iface))
