# Security policy

## Reporting a vulnerability

Please report vulnerabilities privately using GitHub private vulnerability reporting:

https://github.com/benjiidelpech-ctrl/gh-lucky-green/security/advisories/new

Do not open a public issue for a security problem. Include the affected version, what you observed, and steps to reproduce. You will get an acknowledgement and a follow-up in that advisory thread.

## Scope

gh-lucky-green is a local bash script (`gh-lucky-green`). It only reads the GitHub REST API through the `gh` CLI and your existing login, and sends no data anywhere else. Reports about writing outside its temporary directory, running unexpected commands, leaking the token, or making requests other than `GET` (including any GraphQL request) are in scope.

## Supported versions

Only the latest release receives fixes.

## Support

Bug reports and questions: https://github.com/benjiidelpech-ctrl/gh-lucky-green/issues
