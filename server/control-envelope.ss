;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified typed control-plane receipt envelope (`server/control-envelope.ss`):
;;; consolidates optional per-plane receipts across Sync, SSE, Causal-Bypass,
;;; and zero-LLM short-circuit response paths into one final struct.

(export control-plane-envelope
        control-plane-envelope?
        make-control-plane-envelope
        control-plane-envelope-evo-receipt
        control-plane-envelope-gf-receipt
        control-plane-envelope-ct-receipt
        control-plane-envelope-fl-receipt
        control-plane-envelope-ca-receipt
        control-plane-envelope-sg-receipt
        control-plane-envelope-ec-receipt
        control-plane-envelope-receipt-count
        attach-control-plane-envelope!)

(defstruct control-plane-envelope
  (evo-receipt
   gf-receipt
   ct-receipt
   fl-receipt
   ca-receipt
   sg-receipt
   ec-receipt)
  final: #t)

(def (control-plane-envelope-receipt-count env)
  => :fixnum
  (if (not (control-plane-envelope? env))
    0
    (using (e env :- control-plane-envelope)
      (fx+ (if (hash-table? e.evo-receipt) 1 0)
           (if (hash-table? e.gf-receipt) 1 0)
           (if (hash-table? e.ct-receipt) 1 0)
           (if (hash-table? e.fl-receipt) 1 0)
           (if (hash-table? e.ca-receipt) 1 0)
           (if (hash-table? e.sg-receipt) 1 0)
           (if (hash-table? e.ec-receipt) 1 0)))))

(def (attach-control-plane-envelope! (kont-meta :~ hash-table?) env)
  => :void
  (when (control-plane-envelope? env)
    (using (e env :- control-plane-envelope)
      (when (hash-table? e.evo-receipt)
        (hash-put! kont-meta "evolution_receipt" e.evo-receipt))
      (when (hash-table? e.gf-receipt)
        (hash-put! kont-meta "graph_frontier" e.gf-receipt))
      (when (hash-table? e.ct-receipt)
        (hash-put! kont-meta "convergent_trunk" e.ct-receipt))
      (when (hash-table? e.fl-receipt)
        (hash-put! kont-meta "fleet_orchestrator" e.fl-receipt))
      (when (hash-table? e.ca-receipt)
        (hash-put! kont-meta "governed_context" e.ca-receipt))
      (when (hash-table? e.sg-receipt)
        (hash-put! kont-meta "security_gates" e.sg-receipt))
      (when (hash-table? e.ec-receipt)
        (hash-put! kont-meta "epistemic_consolidation" e.ec-receipt))))
  (void))
