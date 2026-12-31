---
title: 如何为租户用户生成 kubeconfig
linkTitle: 生成租户 kubeconfig
description: 在 Cozystack 中为租户用户生成 kubeconfig 文件的指南。
weight: 30
aliases:
- /docs/v1.7/operations/faq/generate-kubeconfig
source_digest: sha256:afc8fc0b4671aac2898f82b22a881374d05ad13c7c583db62e37a57eb387d535
l10n: mt
translation_review: auto-reviewed
---

使用以下脚本为租户用户生成 `kubeconfig`。
执行后会生成一个租户 kubeconfig 文件，你可以直接提供给目标用户使用。


```bash
SERVER=$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
kubectl get secret tenant-root -n tenant-root -o go-template='
apiVersion: v1
kind: Config
clusters:
- name: tenant-root
  cluster:
    server: '"$SERVER"'
    certificate-authority-data: {{ index .data "ca.crt" }}
contexts:
- name: tenant-root
  context:
    cluster: tenant-root
    namespace: {{ index .data "namespace" | base64decode }}
    user: tenant-root
current-context: tenant-root
users:
- name: tenant-root
  user:
    token: {{ index .data "token" | base64decode }}
' \
> tenant-root.kubeconfig
```
