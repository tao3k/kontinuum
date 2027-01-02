;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure Research Paper & Literature Monograph Catalog (`dev/paper/objects.ss`).
;;; Zero formal verification runners, zero duplicate crucibles, zero subprocesses.
(import (only-in :clan/poo/object .o .@)
        (only-in :std/list/list find))

(export monographs
        lookup-monograph
        monograph-count
        paper-report)

(declare (block) (standard-bindings) (extended-bindings))

(def monographs
  (list
    (.o id:     'edvm-causal-manifold-and-cone-plasticity
        title:  "Quaternary Right-Affine Hybrid Causal Manifold and Continuation-Cone Plasticity"
        source: "https://arxiv.org/abs/2612.32186 | https://arxiv.org/abs/2612.29462 | https://arxiv.org/abs/2610.05484"
        path:   "dev/paper/edvm-causal-manifold-and-cone-plasticity.org"
        focus:  "Hybrid Gated-DeltaNet + Short-Conv1D + GQA causal seam surgery and continuation-cone LoRA-WY isolation")
    (.o id:     'edvm-virtual-memory-and-progressive-bitplanes
        title:  "Epistemic Virtual Memory, Physical EMUU-KV COW, and Progressive Bitplane Attention"
        source: "https://arxiv.org/abs/2611.18402 | https://arxiv.org/abs/2610.14921"
        path:   "dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org"
        focus:  "Physical block-paged EMUU-KV COW sharing, dual-view OOPP hardware block skipping, and progressive bitplanes")
    (.o id:     'edvm-concept-quotient-and-bellman-spacetime
        title:  "Multi-Rate Concept Quotient, Conformal VCE-2, and Coordinate-Pinned Bellman Spacetime"
        source: "https://arxiv.org/abs/2612.11044 | https://arxiv.org/abs/2611.09318"
        path:   "dev/paper/edvm-concept-quotient-and-bellman-spacetime.org"
        focus:  "Information-theoretic vocabulary pruning, ephemeral CoT isolation, and coordinate-pinned latent recurrence")
    (.o id:     'edvm-micro-quantum-and-holographic-evolution
        title:  "Preemptive SRFI-226 Micro-Quanta, Holographic MoE Co-Routing, and Pareto Evolution"
        source: "https://srfi.schemers.org/srfi-226/ | https://srfi.schemers.org/srfi-230/"
        path:   "dev/paper/edvm-micro-quantum-and-holographic-evolution.org"
        focus:  "One-shot delimited continuations, zero-copy HoL mitigation, and closed-loop hardware-counter tuning")
    (.o id:     'edvm-byzantine-federation-and-shannon-channel
        title:  "Open-Extensible Two-Sort Byzantine Federation and Cross-Silicon Shannon Source-Channel Law"
        source: "https://arxiv.org/abs/2611.12062"
        path:   "dev/paper/edvm-byzantine-federation-and-shannon-channel.org"
        focus:  "Shannon rate-distortion subsumption over degenerate Roofline and linear 2M cross-silicon federation")))

(def (lookup-monograph (id : :symbol))
  (or (find (lambda (m) (eq? id (.@ m id))) monographs)
      (error "Unknown research monograph" id)))

(def (monograph-count) => :fixnum
  (length monographs))

(def (paper-report (selector : :string)) => :string
  (if (or (equal? selector "") (equal? selector "--list"))
    (let ((out (open-output-string)))
      (for-each
        (lambda (m)
          (display (symbol->string (.@ m id)) out)
          (display "  " out)
          (display (.@ m path) out)
          (display "\n  " out)
          (display (.@ m title) out)
          (newline out))
        monographs)
      (get-output-string out))
    (let* ((m (lookup-monograph (string->symbol selector)))
           (p (.@ m path)))
      (if (file-exists? p)
        (call-with-input-file p (lambda (port) (or (read-line port #f) "")))
        (error "Missing monograph org file" p)))))
