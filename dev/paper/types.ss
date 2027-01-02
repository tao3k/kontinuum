;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Types for `Dev.paper` (CS/OS & Frontier Research Paper Monographs).
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/type define-type Record Symbol String List Function.))

(export PaperMonographType
        PaperScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(define-type PaperMonographType
  (.cc (Record
         id:      [Symbol]
         title:   [String]
         source:  [String]
         path:    [String]
         focus:   [String])
       sealed: #t))

(define-type PaperScopeType
  (.cc (Record
         monographs:       [(List PaperMonographType)]
         lookup-monograph: [(.cc Function. inputs: [Symbol] outputs: [PaperMonographType])]
         monograph-count:  [(.cc Function. inputs: [] outputs: [Integer])]
         report:           [(.cc Function. inputs: [String] outputs: [String])])
       identity: 'paper/scope
       sealed: #t))
