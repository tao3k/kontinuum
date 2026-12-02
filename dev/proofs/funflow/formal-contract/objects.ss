;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Formal Verification FunFlow Constructor & DAG Composition
;;; (`Proofs.Funflow`, ADR-0045).
;;;
;;; Purely functional & side-effect free: constructs immutable `PureCAS.`
;;; FunFlow proof-unit descriptors mounted directly inside Yuanxu `interface.ss`
;;; `core.exports.funflow`, enabling atomic scope determination and functional
;;; composition into Tarjan-validated `funflow-dag-build` graphs.

(import (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/durable-dag
                 PureCAS.
                 ParallelFrontierStrategy.
                 funflow-dag-node
                 funflow-dag-build
                 funflow-canonical-sha256))

(export make-formal-proof-funflow
        formal-funflow-all-files
        formal-funflow-matches-paths?
        formal-funflow-compose-dag)

(def (path-basename-no-ext path ext)
  (let* ((n (string-length path))
         (slash (let lp ((i (- n 1)))
                  (cond ((< i 0) -1)
                        ((char=? (string-ref path i) #\/) i)
                        (else (lp (- i 1))))))
         (base (substring path (+ slash 1) n))
         (bn (string-length base))
         (en (string-length ext)))
    (if (and (>= bn en) (string=? (substring base (- bn en) bn) ext))
      (substring base 0 (- bn en))
      base)))

(def (cbmc-harness-name path)
  ;; `dev/proofs/cbmc/<name>/harness.c` -> `<name>`
  (let* ((n (string-length path))
         (s1 (let lp ((i (- n 1)))
               (cond ((< i 0) -1)
                     ((char=? (string-ref path i) #\/) i)
                     (else (lp (- i 1)))))))
    (if (<= s1 0)
      path
      (let ((s0 (let lp ((i (- s1 1)))
                  (cond ((< i 0) -1)
                        ((char=? (string-ref path i) #\/) i)
                        (else (lp (- i 1)))))))
        (substring path (+ s0 1) s1)))))

(def (str-prefix-match? pre s)
  (let ((pl (string-length pre)) (sl (string-length s)))
    (and (<= pl sl) (string=? (substring s 0 pl) pre))))

(def (dedup-strings xs)
  (let ((seen (make-hash-table)))
    (let lp ((rest xs) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((s (car rest)))
          (if (hash-key? seen s)
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen s #t)
              (lp (cdr rest) (cons s acc)))))))))

(def (formal-funflow-all-files ff)
  (let* ((q1 (.ref ff 'quint-spec))
         (q2 (.ref ff 'quint-adversarial))
         (base (append (.ref ff 'scope-paths)
                       (if (string? q1) (list q1) '())
                       (if (string? q2) (list q2) '())
                       (.ref ff 'lean-suites)
                       (.ref ff 'cbmc-harnesses))))
    (dedup-strings base)))

;; Pure atomic scope matcher: returns `#t` iff any path in `changed-paths`
;; intersects this proof unit's governed `scope-paths`, its own Quint/Lean/CBMC
;; files, or its Yuanxu proof directory `dev/proofs/quint/<identity>/`.
(def (formal-funflow-matches-paths? ff changed-paths)
  (let* ((id-str (symbol->string (.ref ff 'identity)))
         (unit-dir (string-append "dev/proofs/quint/" id-str "/"))
         (test-dir (string-append "t/yanxu/Proofs.Quint/" id-str "/"))
         (watched (formal-funflow-all-files ff)))
    (let lp ((xs changed-paths))
      (if (null? xs)
        #f
        (let ((p (car xs)))
          (if (or (and (member p watched) #t)
                  (str-prefix-match? unit-dir p)
                  (str-prefix-match? test-dir p))
            #t
            (lp (cdr xs))))))))

;; Pure functional builder for an Interface-Mounted Formal Proof FunFlow unit.
;; Zero side effects and zero filesystem I/O at module load time!
(def (make-formal-proof-funflow
      identity: id-sym
      scope-paths: (paths '())
      quint-spec: (q-spec #f)
      quint-adversarial: (q-adv #f)
      quint-invariant: (q-inv "invAll")
      lean-suites: (le-suites '())
      cbmc-harnesses: (cb-harnesses '()))
  (let* ((id-str (symbol->string id-sym))
         (build-specs
          (lambda ()
            (let ((specs '()))
              (when (string? q-spec)
                (set! specs
                  (cons (.o bind-these: #f
                            id: (string->symbol (string-append "quint/sim/" id-str))
                            unit: id-sym
                            family: 'quint
                            role: 'sim
                            file: q-spec
                            invariant: q-inv
                            effect-class: PureCAS.)
                        specs)))
              (when (string? q-adv)
                (set! specs
                  (cons (.o bind-these: #f
                            id: (string->symbol (string-append "quint/adv/" id-str))
                            unit: id-sym
                            family: 'quint
                            role: 'adv
                            file: q-adv
                            invariant: #f
                            effect-class: PureCAS.)
                        specs)))
              (for-each
               (lambda (lf)
                 (let ((stem (path-basename-no-ext lf ".lean")))
                   (set! specs
                     (cons (.o bind-these: #f
                               id: (string->symbol (string-append "lean/" stem))
                               unit: id-sym
                               family: 'lean
                               role: 'suite
                               file: lf
                               invariant: #f
                               effect-class: PureCAS.)
                           specs))))
               le-suites)
              (for-each
               (lambda (cf)
                 (let ((cname (cbmc-harness-name cf)))
                   (set! specs
                     (cons (.o bind-these: #f
                               id: (string->symbol (string-append "cbmc/" cname))
                               unit: id-sym
                               family: 'cbmc
                               role: 'harness
                               file: cf
                               invariant: #f
                               effect-class: PureCAS.)
                           specs))))
               cb-harnesses)
              (reverse specs)))))
    (letrec ((self
              (.o bind-these: #f
                  identity: id-sym
                  scope-paths: paths
                  quint-spec: q-spec
                  quint-adversarial: q-adv
                  quint-invariant: q-inv
                  lean-suites: le-suites
                  cbmc-harnesses: cb-harnesses
                  effect-class: PureCAS.
                  node-specs: build-specs
                  matches-paths?: (lambda (changed)
                                    (formal-funflow-matches-paths? self changed)))))
      self)))

;; Pure functional FunFlow DAG composition over one or more interface-mounted
;; `FormalProofFunflow` objects (validated by FunFlow Tarjan SCC & canonical SHA-256).
(def (formal-funflow-compose-dag funflows (workers 8))
  (let* ((seen (make-hash-table-eq))
         (nodes '()))
    (for-each
     (lambda (ff)
       (for-each
        (lambda (sp)
          (let ((nid (.ref sp 'id)))
            (unless (hash-key? seen nid)
              (hash-put! seen nid #t)
              (let ((code-dig (funflow-canonical-sha256
                               (list nid (.ref sp 'family) (.ref sp 'role)
                                     (.ref sp 'file) (.ref sp 'invariant))))
                    (in-dig (funflow-canonical-sha256
                             (list (.ref sp 'unit) (.ref sp 'file) (.ref ff 'scope-paths)))))
                (set! nodes
                  (cons (funflow-dag-node nid
                                          needs: '()
                                          source-cut: "kontinuum-formal-interface.v1"
                                          step-code-digest: code-dig
                                          env-digest: "formal-contract.v1"
                                          input-digest: in-dig
                                          effect-class: PureCAS.)
                        nodes))))))
        ((.ref ff 'node-specs))))
     funflows)
    (let ((strategy (.o (:: @ ParallelFrontierStrategy.)
                        name: 'kontinuum-interface-formal-frontier
                        max-concurrency: (max 1 workers))))
      (funflow-dag-build (reverse nodes) strategy: strategy))))
