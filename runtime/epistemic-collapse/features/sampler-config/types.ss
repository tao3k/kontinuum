;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Contracts, Structs & `:std/interface` Boundary for
;;; `(decode +sampler-config)`
;;; (`runtime/epistemic-collapse/features/sampler-config/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (struct-out sampling-params)
  (interface-out SamplerConfigIface)
  DecodeSamplerConfigFeatureContract)

(defstruct sampling-params
  ((temperature        :- :flonum)
   (top-p              :- :flonum)
   (min-p              :- :flonum)
   (top-k              :- :fixnum)
   (repetition-penalty :- :flonum)
   (presence-penalty   :- :flonum)
   (frequency-penalty  :- :flonum)
   (seed               :- :integer)
   (logprobs?          :- :boolean)
   (top-logprobs       :- :fixnum)
   (bias-ids           :- :s32vector)
   (bias-vals          :- :f64vector)
   (bias-len           :- :fixnum))
  final: #t)

(interface SamplerConfigIface
  (validate-request obj)
  (parse-params obj (default-seed : :integer)) => sampling-params
  (needs-host-sampler? (sp :? sampling-params)) => :boolean
  (needs-history? (sp :? sampling-params)) => :boolean
  (with-choice-seed (sp : sampling-params) (choice-idx : :fixnum)) => sampling-params
  (build-openai-logprobs (is-chat? : :boolean) (entries : :list)))

(def DecodeSamplerConfigFeatureContract
  (make-feature-scope-contract
    'decode/sampler-config-feature
    'sampler-config
    'decode-sampler-config
    'deterministic-multimode-sampler-config-and-logprobs
    required-export-slot: 'sampler-config-iface))
