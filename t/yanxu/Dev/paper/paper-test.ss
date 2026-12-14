;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import :std/test :clan/poo/object :tao3k/kontinuum/init)
(export paper-test)
(def paper-test
  (test-suite "Dev.paper"
    (test-case "each published study exposes scoped evidence and verifies its registered stage"
      (def paper (.get Dev paper))
      (def entries (.@ paper ideas))
      (def ids (map (lambda (item) (.@ item id)) entries))
      (def studies '(graph-kv-structural-wake graph-kv-conditional-resume graph-kv-coded-delivery graph-kv-early-signal graph-kv-lookahead graph-kv-residual-dispatch graph-kv-recovery-demand continuation-decision-demand structural-decision-panel suffix-rejoin entropy-gated-branching nested-stores multi-resumption-state
                     smc-steering arbor-kv sequential-vs-parallel cypress legion regent exo2 terra
                     delimited-control effect-handlers tilelang mlir sglang))
      (for-each (lambda (id) (check (length (filter (lambda (key) (eq? id key)) ids)) => 1)) ids)
      (for-each
       (lambda (id)
         (check (and (memq id ids) #t) => #t)
         (check ((.@ paper verify-idea) id) =>
                (if (memq id '(graph-kv-structural-wake graph-kv-conditional-resume graph-kv-coded-delivery graph-kv-early-signal graph-kv-lookahead graph-kv-residual-dispatch graph-kv-recovery-demand continuation-decision-demand structural-decision-panel suffix-rejoin entropy-gated-branching)) 'formally-verified 'modeled)))
       studies)
      (check-exception ((.@ paper verify-idea) 'missing) exception?))
    (test-case "the public catalog reports sources, declarations and open work for every entry"
      (def paper (.get Dev paper))
      (def output ((.@ paper report) ""))
      (for-each (lambda (item)
                  (let* ((l  (.@ item lean))
                         (ls (if (list? l) l [l]))
                         (q  (.@ item quint))
                         (qs (if (list? q) q [q])))
                    (for-each (lambda (s) (check (and (string-contains output s) #t) => #t))
                              (append
                                [(.@ item title) (.@ item source) (.@ item claim) (.@ item coverage)
                                 (.@ item next) (.@ (.@ item sysml) path)]
                                (map (lambda (r) (.@ r path)) ls)
                                (map (lambda (r) (.@ r path)) qs)))))
                (.@ paper ideas)))))
