;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(epistemic-plane +bucket-zero-gossip)` (`48.04`).

(import (only-in :clan/poo/type define-type Record Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export BucketZeroGossipFeatureContract)

(define-type BucketZeroGossipFeatureContract
  (Record
    bucket-zero-gossip:
    [(Record feature:                       [(Exactly 'bucket-zero-gossip)]
             bucket-class:                  [(Exactly 0)]
             max-payload-bytes:             [(Exactly 4032)]
             law3-risk-cap-mnats:           [(Exactly 105)]
             bucket-zero-pack-crdt-frame!:  [ProcedureType]
             bucket-zero-admit-crdt-frame!: [ProcedureType]
             bucket-zero-gossip-stats:      [ProcedureType])]))
