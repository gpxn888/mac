#!/bin/zsh
cd "${0:A:h}"
[[ -x bridge && bridge -nt Bridge.swift ]] || swiftc Bridge.swift -o bridge || exit 1
exec /usr/bin/python3 server.py
