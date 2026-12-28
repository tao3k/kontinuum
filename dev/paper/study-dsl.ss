;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Four-Plane Study Registry DSL Constructors (`dev/paper/study-dsl.ss`).

(import (only-in :clan/poo/object .o .@))

(export
  reference
  sysml-contract
  lean-proof
  quint-model
  cbmc-harness
  process-check
  crucible-check
  milestone
  as-ref-list
  modeled-stage
  cbmc-command-for
  formal-stage
  implemented-stage
  edvm-study)

(def (reference file anchors)
  (.o path: file declarations: anchors))

(def (sysml-contract file . anchors)
  (reference (string-append "dev/sysml/" file ".sysml") anchors))

(def (lean-proof file . names)
  (reference (string-append "dev/proofs/lean/" file ".lean")
             (map (lambda (n) (string-append "theorem " n)) names)))

(def (quint-model file . names)
  (reference (string-append "dev/proofs/quint/" file ".qnt")
             (map (lambda (n) (string-append "run " n)) names)))

(def (cbmc-harness dir . decls)
  (reference (string-append "dev/proofs/cbmc/" dir "/harness.c") decls))

(def (process-check sid command expected)
  (.o kind: 'process study-id: sid argv: command markers: expected))

(def (crucible-check sid expected)
  (.o kind: 'empirical-crucible study-id: sid argv: [] markers: expected))

(def (milestone stage-sym paths gates)
  (.o stage: stage-sym artifacts: paths checks: gates))

(def (as-ref-list x)
  (if (list? x) x [x]))

(def (modeled-stage study-id sys package)
  (def ss (as-ref-list sys))
  (def ps (if (list? package) package [package]))
  (milestone 'modeled
    (map (lambda (r) (.@ r path)) ss)
    (map (lambda (r pkg)
           (let ((sp (.@ r path)))
             (process-check study-id
               ["sysml" "-strict" "-no-record-cache" "-validate" sp]
               [(string-append "package " pkg) "no errors"])))
         ss ps)))

(def (cbmc-command-for path unwind-str floatbv?)
  (append ["cbmc"]
          (if floatbv? ["--floatbv"] [])
          ["--bounds-check" "--signed-overflow-check"
           "--unwind" unwind-str "--unwinding-assertions" path]))

(def (formal-stage study-id lean-refs quint-refs cbmc-refs cbmc-unwind floatbv?)
  (def ls (as-ref-list lean-refs))
  (def qs (as-ref-list quint-refs))
  (def cs (as-ref-list cbmc-refs))
  (milestone 'formally-verified
    (append (map (lambda (r) (.@ r path)) ls)
            (map (lambda (r) (.@ r path)) qs)
            (map (lambda (r) (.@ r path)) cs))
    (append
      (map (lambda (r)
             (process-check study-id
               ["bash" "dev/formal-dispatch.sh" "lean-suite" (.@ r path)]
               ["LEAN_SUITE_OK"]))
           ls)
      (map (lambda (r)
             (process-check study-id
               ["quint" "typecheck" (.@ r path)]
               []))
           qs)
      (map (lambda (r)
             (process-check study-id
               (cbmc-command-for (.@ r path) cbmc-unwind floatbv?)
               ["VERIFICATION SUCCESSFUL"]))
           cs))))

(def (implemented-stage study-id monograph-path runtime-artifacts markers)
  (milestone 'implemented
    (cons monograph-path runtime-artifacts)
    [(crucible-check study-id markers)]))

(def (edvm-study
       key study-title study-url mono-path question scope pending
       sys sys-pkg lean-refs quint-refs cbmc-refs
       cbmc-unwind floatbv? runtime-artifacts expected-markers)
  (.o id:         key
      title:      study-title
      source:     study-url
      monograph:  mono-path
      claim:      question
      coverage:   scope
      next:       pending
      sysml:      sys
      lean:       lean-refs
      quint:      quint-refs
      cbmc:       cbmc-refs
      milestones: [(modeled-stage key sys sys-pkg)
                   (formal-stage key lean-refs quint-refs cbmc-refs cbmc-unwind floatbv?)
                   (implemented-stage key mono-path runtime-artifacts expected-markers)]))
