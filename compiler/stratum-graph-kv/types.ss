;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Compiler.StratumGraphKv`.
;;; Stateless canonicalization, wire projection, rebase, and Ascent table
;;; analysis; all stateful Graph-EMMU-KV lifecycle lives in `runtime/emmu-kv/`.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))
(export StratumGraphKvScopeType)

(define-type StratumGraphKvScopeType
  (.cc (Record sexpr->canonical-string:    [ProcedureType]
               fnv1a-64-string:            [ProcedureType]
               render-node-wire-fields:    [ProcedureType]
               linearize-node-table:       [ProcedureType]
               transitive-invalidated-ids: [ProcedureType]
               pic-eligible-ids:           [ProcedureType]
               epoch-rebase-node-table:    [ProcedureType]
               ascent-analyze-table:       [ProcedureType])
       identity: 'stratum-graph-kv/scope))
