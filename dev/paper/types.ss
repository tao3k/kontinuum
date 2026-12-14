;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol String List Or Function.))
(export PaperScopeType)

(define-type CheckType
  (.cc (Record argv: [(List String)] markers: [(List String)]) sealed: #t))
(define-type MilestoneType
  (.cc (Record stage: [Symbol] artifacts: [(List String)] checks: [(List CheckType)]) sealed: #t))
(define-type ReferenceType
  (.cc (Record path: [String] declarations: [(List String)]) sealed: #t))
(define-type IdeaType
  (.cc (Record id: [Symbol] title: [String] source: [String] claim: [String] next: [String]
               sysml: [ReferenceType]
               lean: [(Or ReferenceType (List ReferenceType))]
               quint: [(Or ReferenceType (List ReferenceType))] coverage: [String]
               milestones: [(List MilestoneType)]) sealed: #t))
(define-type PaperScopeType
  (.cc (Record ideas: [(List IdeaType)]
               report: [(.cc Function. inputs: [String] outputs: [String])]
               verify-idea: [(.cc Function. inputs: [Symbol] outputs: [Symbol])])
       identity: 'paper/scope sealed: #t))
