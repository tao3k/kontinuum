;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type Type. Function. Object Record String Symbol)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export StatsAlist
        RecurrentStatePrototypesType
        RecurrentStateContractsType
        RecurrentStateScopeType)

(define-type (StatsAlist @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap pair? v))))

(define-type RecurrentStatePrototypesType
  (.cc (Record base: [Object]
               paged-kv: [Object]
               mla-latent: [Object]
               hybrid-ssm: [Object])
       sealed: #t))

(define-type RecurrentStateContractsType
  (.cc (Record recurrent-state: [Type])
       sealed: #t))

(define-type RecurrentStateScopeType
  (.cc (Record create-kv-pool: [(.cc Function. inputs: [] optional: [Integer] outputs: [KVPoolType])]
               kv-pool-stats: [(.cc Function. inputs: [KVPoolType] outputs: [StatsAlist])]
               make-initial-state: [(.cc Function. inputs: [KVPoolType] optional: [Object String] outputs: [RecurrentStateContract])]
               state-fork: [(.cc Function. inputs: [RecurrentStateContract] outputs: [RecurrentStateContract])]
               state-append-token: [(.cc Function. inputs: [RecurrentStateContract String] outputs: [RecurrentStateContract])]
               state-reclaim!: [(.cc Function. inputs: [RecurrentStateContract] outputs: [Integer])]
               state-offload-hbm!: [(.cc Function. inputs: [RecurrentStateContract] optional: [Symbol] outputs: [StatsAlist])]
               state-prefetch-hbm!: [(.cc Function. inputs: [RecurrentStateContract] outputs: [StatsAlist])]
               prototypes: [RecurrentStatePrototypesType]
               contracts: [RecurrentStateContractsType])
       identity: 'recurrent-state/scope
       sealed: #t))
