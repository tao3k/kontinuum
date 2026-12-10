;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +emmu-scope-runtime)`.

(import (only-in :clan/poo/object .o object?)
        "./scope.ss")

(export EmmuKvEmmuScopeRuntimeExports
        EnableEmmuKvEmmuScopeRuntime)

(def EmmuKvEmmuScopeRuntimeExports
  (.o (feature := 'emmu-kv-emmu-scope-runtime)
      (implementation := 'emmu-kv-pure-scheme-cow-scope-memtree-and-packstore)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/interface)
      (emmu-scope-runtime-iface := (make-emmu-scope-runtime-iface))
      (open-rt := idwr-emmu-rt-open)
      (close-rt! := idwr-emmu-rt-close!)
      (open-scope := idwr-emmu-scope-open)
      (fork-scope := idwr-emmu-scope-fork)
      (publish-scope! := idwr-emmu-scope-publish!)
      (decide! := idwr-emmu-scope-decide!)
      (decide-multi! := idwr-emmu-scope-decide-multi!)
      (adapt-payload-plan := idwr-emmu-scope-adapt-payload-plan)
      (scope-len := idwr-emmu-scope-len)
      (scope-h-spine := idwr-emmu-scope-h-spine)
      (close-scope! := idwr-emmu-scope-close!)
      (decide-hier! := idwr-emmu-scope-decide-hier!)
      (search-step-fork! := idwr-emmu-search-step-fork!)
      (park-cartridge! := idwr-emmu-scope-park-cartridge!)
      (repark-symbolic! := idwr-emmu-scope-repark-symbolic!)
      (recall-cartridge! := idwr-emmu-scope-recall-cartridge!)
      (memtree-recall! := idwr-emmu-memtree-recall!)
      (open-packstore := idwr-packstore-open)
      (close-packstore! := idwr-packstore-close!)
      (park-pack! := idwr-emmu-scope-park-pack!)
      (recall-pack! := idwr-emmu-scope-recall-pack!)
      (retract-compact! := idwr-emmu-scope-pack-retract-compact!)
      (generate-tokens! := idwr-emmu-scope-generate-tokens!)))

(def (EnableEmmuKvEmmuScopeRuntime (inherited :~ object?))
  (.o (:: self inherited)
      (emmu-scope-runtime := EmmuKvEmmuScopeRuntimeExports)))
