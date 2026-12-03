;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Object Record))
(export SlotSpecList
        ProfileCatalogObject
        ProfileProtocolProcedure
        InferenceProfilesScopeType)

(define-type (SlotSpecList @ Type.)
  .element?: list?)

(define-type (ProfileCatalogObject @ Type.)
  .element?: (lambda (v) (not (not v))))

(define-type (ProfileProtocolProcedure @ Type.)
  .element?: procedure?)

(define-type InferenceProfilesScopeType
  (.cc (Record slot-specs: [SlotSpecList]
               default-slots: [Object]
               governance-floor: [Object]
               exec: [Object]
               tiering: [Object]
               assurance: [Object]
               registry: [ProfileCatalogObject]
               models: [Object]
               hardware: [Object]
               kernels: [Object]
               serving: [Object]
               bundle-base: [Object]
               profile-schema: [ProfileProtocolProcedure]
               derive-profile: [ProfileProtocolProcedure]
               diff-profiles: [ProfileProtocolProcedure]
               compose-bundle: [ProfileProtocolProcedure]
               lower-bundle: [ProfileProtocolProcedure]
               validate-bundle: [ProfileProtocolProcedure]
               explain-bundle: [ProfileProtocolProcedure]
               select-kernel-rule: [ProfileProtocolProcedure]
               apply-tuning-patch: [ProfileProtocolProcedure])
       identity: 'inference-profiles/scope
       sealed: #t))
