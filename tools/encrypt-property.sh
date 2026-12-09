#!/bin/bash
# เข้ารหัสค่าสำหรับ secure-poc.yaml ด้วย library ของ secure properties module ใน ~/.m2
# ใช้:  tools/encrypt-property.sh <key> <value>      ได้ ![...] ไปวางใน secure-poc.yaml
set -e
M2=~/.m2/repository
CP="$M2/com/mulesoft/modules/mule-secure-configuration-property-module/1.3.0/mule-secure-configuration-property-module-1.3.0-mule-plugin.jar:$M2/org/mule/mule-encryption/1.3.2/mule-encryption-1.3.2.jar"
JAVA=$(ls -d /Applications/AnypointStudio.app/Contents/Eclipse/plugins/org.mule.tooling.jdk.macosx.aarch64_*/Contents/Home/bin/java | tail -1)
exec "$JAVA" -cp "$CP" "$(dirname "$0")/EncryptProperty.java" "$@"
