;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compact Zero-Eviction Host/UMA Engram N-Gram Prior
;;; (`runtime/decode/engram-prior.ss`, ADR-0154, REQ-MPLAT-6).
;;;
;;; Algorithmic core (`+ngram-engram`, `OpenAddressedEngramPrior.`) is converged
;;; into top-level Yuanxu `:tao3k/kontinuum/std/algorithms/ngram-engram`.
;;; This module adds platform memory-budget admission (`check-platform-memory-budget`)
;;; across `unified` (UMA) and `discrete` (pinned host RAM) accelerator topologies.

(import (only-in :clan/poo/object .def .o .@ .+)
        :tao3k/kontinuum/std/algorithms/ngram-engram
        "platform-profile.ss")

(export
  +engram-bytes-per-slot+
  +engram-empty-key+
  engram-capacity-footprint-bytes
  engram-capacity-footprint-mb
  engram-hash-context
  (struct-out engram-table)
  make-engram-table-admitted
  engram-reset!
  engram-insert!
  engram-insert-sequence!
  engram-query-into!
  engram-query-list
  OpenAddressedEngramPrior.
  EngramPriorTable.
  make-engram-prior)

;; Fail-closed admitted constructor honoring BOTH `unified` and `discrete` topologies.
;; Returns `(values table-or-#f memory-admission-report)`.
(def (make-engram-table-admitted profile
                                 (requested-slots : :fixnum)
                                 model-mb dev-rt-mb dev-dr-mb host-rt-mb
                                 (max-order 4)
                                 (max-fanout 3)
                                 (io-override #f))
  (let* ((cap (if (fx<= requested-slots 16) 16 (engram-next-pow2 requested-slots)))
         (mb  (engram-capacity-footprint-mb cap))
         (rep (check-platform-memory-budget
                profile model-mb dev-rt-mb dev-dr-mb host-rt-mb mb io-override)))
    (if (not (memory-admission-report-admitted? rep))
      (values #f rep)
      (values (make-engram-table-raw cap max-order max-fanout rep) rep))))

;; Genuine POO Engram Prior Prototype inheriting top-level `OpenAddressedEngramPrior.`
(.def (EngramPriorTable. self [OpenAddressedEngramPrior.])
  profile: UnifiedAmxProfile.
  table:   #f
  .admitted?:     (lambda () (not (not (.@ self table))))
  .footprint-mb:  (lambda () (let ((t (.@ self table))) (if t (engram-table-footprint-mb t) 0)))
  .entry-count:   (lambda () (let ((t (.@ self table))) (if t (unbox (engram-table-count-box t)) 0)))
  .seed-sequence!:
  (lambda (seq (base-score 750))
    (engram-insert-sequence! (.@ self table) seq base-score))
  .query-into!:
  (lambda (ctx ctx-len out-toks out-scores max-out)
    (engram-query-into! (.@ self table) ctx ctx-len out-toks out-scores max-out))
  .query:
  (lambda (ctx (max-out 4))
    (engram-query-list (.@ self table) ctx max-out)))

(def (make-engram-prior profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                        (max-order 4) (max-fanout 3) (io-override #f))
  (let-values (((tbl rep)
                (make-engram-table-admitted
                  profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                  max-order max-fanout io-override)))
    (values
      (and tbl (.+ EngramPriorTable. (.o profile: profile table: tbl)))
      rep)))
