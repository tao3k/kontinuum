;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-file property-based test suite mirroring
;;; `PersistentAstAndGraftOnlyTraceJitLaw.lean` Sections 1-2.

(import :std/test
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter)

(export persistent-ast-and-graft-only-trace-jit-test)

(def persistent-ast-and-graft-only-trace-jit-test
  (test-suite "persistent-ast-and-graft-only-trace-jit"
    (test-case "Section 1: prefetch-continuous graft-only Trace-JIT preemption admission"
      (check (trace-jit-preempt-dflash-admissible? #t #t #t #t) => #f)
      (check (trace-jit-preempt-dflash-admissible? #t #t #t #f) => #f)
      (check (trace-jit-preempt-dflash-admissible? #t #t #f #t) => #t)
      (check (trace-jit-preempt-dflash-admissible? #t #f #t #t) => #t)
      (check (trace-jit-preempt-dflash-admissible? #f #f #f #t) => #f)
      (check (trace-jit-preempt-dflash-admissible? #t #t #f #f) => #f))

    (test-case "Section 2: cross-turn Streaming-AST begin-turn! clears lexical state & keeps symbols"
      (let ((d (create-streaming-ast-drafter)))
        (streaming-ast-drafter-observe-token! d 10 "```python\n")
        (streaming-ast-drafter-observe-token! d 20 "class ")
        (streaming-ast-drafter-observe-token! d 30 "Counter")
        (streaming-ast-drafter-observe-token! d 40 ":\n")
        (streaming-ast-drafter-observe-token! d 50 "    def ")
        (streaming-ast-drafter-observe-token! d 60 "inc(")
        (check (streaming-ast-drafter-in-code? d) => #t)
        (check (> (streaming-ast-drafter-delim-depth d) 0) => #t)
        (let ((st-before (streaming-ast-drafter-stats d)))
          (check (> (cdr (assq 'entries st-before)) 0) => #t)
          (streaming-ast-drafter-begin-turn! d)
          (check (streaming-ast-drafter-in-code? d) => #f)
          (check (streaming-ast-drafter-delim-depth d) => 0)
          (let ((st-after (streaming-ast-drafter-stats d)))
            (check (cdr (assq 'entries st-after)) => (cdr (assq 'entries st-before)))
            (check (cdr (assq 'sym-entries st-after)) => (cdr (assq 'sym-entries st-before)))))
        (streaming-ast-drafter-reset! d)
        (let ((st-reset (streaming-ast-drafter-stats d)))
          (check (cdr (assq 'entries st-reset)) => 0)
          (check (cdr (assq 'sym-entries st-reset)) => 0))))))
