;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export PlasTreeReshaperFeature)

(.def PlasTreeReshaperFeature
  identity: 'plas-tree-reshaper
  scope-contract: PlasTreeReshaperFeatureScopeType
  exports: (.o plas-tree-reshaper: plas-tree-reshaper-feature))
