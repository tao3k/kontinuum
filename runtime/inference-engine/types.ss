;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record String List)
        (only-in :clan/poo/number Integer)
        (only-in "../recurrent-state/objects.ss" KVPoolType)
        "./objects.ss")
(export BranchSpecList
        AgentSpecList
        BranchScoreFn
        TreeSearchReportType
        DeepTreeReportType
        AgentLifecycleReportType
        InferenceEngineScopeType)

(define-type (BranchSpecList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap pair? v))))

(define-type (AgentSpecList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap list? v))))

(define-type (BranchScoreFn @ Type.)
  .element?: procedure?)

(define-type (TreeSearchReportType @ Type.)
  .element?: tree-search-report?)

(define-type (DeepTreeReportType @ Type.)
  .element?: deep-tree-report?)

(define-type (AgentLifecycleReportType @ Type.)
  .element?: agent-lifecycle-report?)

(define-type InferenceEngineScopeType
  (.cc (Record run-continuation-tree-search:
               [(.cc Function. inputs: [KVPoolType (List String) BranchSpecList BranchScoreFn]
                     optional: [Integer]
                     outputs: [TreeSearchReportType])]
               run-deep-continuation-tree:
               [(.cc Function. inputs: [KVPoolType Integer Integer Integer]
                     outputs: [DeepTreeReportType])]
               run-agent-suspend-lifecycle:
               [(.cc Function. inputs: [KVPoolType AgentSpecList]
                     outputs: [AgentLifecycleReportType])])
       identity: 'inference-engine/scope
       sealed: #t))
