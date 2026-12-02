#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .call)
        (only-in :std/build-script defbuild-script)
        (only-in "./init.ss" tao3k/kontinuum.init.exports))

;; Exclude the entire `Proofs.*` dev mount plane (`Proofs.Funflow`, `Proofs.Quint`, ...)
;; via native Yuanxu dotted mount-scope pruning (excluded mounts stay 100% cold).
(def build-spec
  (.call tao3k/kontinuum.init.exports .make-spec-without mounts: '(Proofs)))

(cond-expand
  (darwin (defbuild-script build-spec optimize: #f))
  (else   (defbuild-script build-spec)))
