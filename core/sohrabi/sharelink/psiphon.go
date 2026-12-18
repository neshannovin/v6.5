// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"bytes"
	"compress/zlib"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// Psiphon's public server-list verification key (not a credential), from
// PattNG PsiphonServerList.kt and Psiphon's public client configuration.
const psiphonSigningKey = "MIICIDANBgkqhkiG9w0BAQEFAAOCAg0AMIICCAKCAgEAt7Ls+/39r+T6zNW7GiVpJfzq/xvL9SBH" +
	"5rIFnk0RXYEYavax3WS6HOD35eTAqn8AniOwiH+DOkvgSKF2caqk/y1dfq47Pdymtwzp9ikpB1C5" +
	"OfAysXzBiwVJlCdajBKvBZDerV1cMvRzCKvKwRmvDmHgphQQ7WfXIGbRbmmk6opMBh3roE42Kcot" +
	"LFtqp0RRwLtcBRNtCdsrVsjiI1Lqz/lH+T61sGjSjQ3CHMuZYSQJZo/KrvzgQXpkaCTdbObxHqb6" +
	"/+i1qaVOfEsvjoiyzTxJADvSytVtcTjijhPEV6XskJVHE1Zgl+7rATr/pDQkw6DPCNBS1+Y6fy7G" +
	"stZALQXwEDN/qhQI9kWkHijT8ns+i1vGg00Mk/6J75arLhqcodWsdeG/M/moWgqQAnlZAGVtJI1O" +
	"geF5fsPpXu4kctOfuZlGjVZXQNW34aOzm8r8S0eVZitPlbhcPiR4gT/aSMz/wd8lZlzZYsje/Jr8" +
	"u/YtlwjjreZrGRmG8KMOzukV3lLmMppXFMvl4bxv6YFEmIuTsOhbLTwFgh7KYNjodLj/LsqRVfwz" +
	"31PgWQFTEPICV7GCvgVlPRxnofqKSjgTWI4mxDhBpVcATvaoBl1L/6WLbFvBsoAUBItWwctO2xal" +
	"KxF5szhGm8lccoc5MZr8kfE0uxMgsxz4er68iCID+rsCAQM="

// UnpackPsiphonList authenticates Psiphon's zlib-compressed JSON envelope
// before handing its plaintext server entries to a native client. Its digest
// identifies the base64 key's ASCII text, not the decoded DER bytes.
func UnpackPsiphonList(packed []byte)([]byte,error){
	if len(packed)>32<<20{return nil,errors.New("Psiphon list exceeds 32 MiB")}
	z,e:=zlib.NewReader(bytes.NewReader(packed));if e!=nil{return nil,errors.New("invalid Psiphon list compression")}
	defer z.Close()
	plain,e:=io.ReadAll(io.LimitReader(z,(64<<20)+1));if e!=nil || len(plain)>64<<20{return nil,errors.New("invalid or oversized Psiphon list")}
	var envelope struct{
		Data string `json:"data"`
		KeyDigest string `json:"signingPublicKeyDigest"`
		Signature string `json:"signature"`
	}
	if json.Unmarshal(plain,&envelope)!=nil || strings.TrimSpace(envelope.Data)==""{return nil,errors.New("invalid or empty Psiphon list envelope")}
	digest,e:=base64.StdEncoding.DecodeString(envelope.KeyDigest)
	expected:=sha256.Sum256([]byte(psiphonSigningKey))
	if e!=nil || subtle.ConstantTimeCompare(digest,expected[:])!=1{return nil,errors.New("Psiphon list names an untrusted signing key")}
	der,e:=base64.StdEncoding.DecodeString(psiphonSigningKey);if e!=nil{return nil,errors.New("invalid Psiphon public key")}
	public,e:=x509.ParsePKIXPublicKey(der);if e!=nil{return nil,errors.New("invalid Psiphon public key")}
	key,ok:=public.(*rsa.PublicKey);if !ok{return nil,errors.New("invalid Psiphon public key type")}
	sig,e:=base64.StdEncoding.DecodeString(envelope.Signature);if e!=nil{return nil,errors.New("invalid Psiphon list signature")}
	sum:=sha256.Sum256([]byte(envelope.Data))
	if rsa.VerifyPKCS1v15(key,crypto.SHA256,sum[:],sig)!=nil{return nil,errors.New("Psiphon list signature check failed")}
	return []byte(envelope.Data),nil
}

func stagePsiphonList(dataDir,workDir string)(string,error){
	for _,name:=range []string{"psiphon_servers.dat","psiphon-servers.dat"}{
		p:=filepath.Join(dataDir,name)
		info,e:=os.Stat(p)
		if os.IsNotExist(e){continue}
		if e!=nil || !info.Mode().IsRegular() || info.Size()>32<<20{return "",errors.New("cannot read bundled Psiphon list")}
		packed,e:=os.ReadFile(p);if e!=nil{return "",errors.New("cannot read bundled Psiphon list")}
		entries,e:=UnpackPsiphonList(packed);if e!=nil{return "",e}
		dest:=filepath.Join(workDir,"psiphon-servers.txt")
		if e:=os.WriteFile(dest,entries,0o600);e!=nil{return "",e}
		return dest,nil
	}
	// Absent bundled data is not fabricated; Psiphon may fetch its signed
	// upstream list itself. A missing executable, by contrast, is an error.
	return "",nil
}
