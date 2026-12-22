# Security

Please don't open a public issue for a security problem. Use [Report a vulnerability](https://github.com/unorderly/railroam/security/advisories/new) on GitHub instead. Only the maintainers can see it.

Especially interesting are:

- the helper, which runs with administrator rights (`Helper`, `Kit/Sources/PhonePort`)
- updates (`Mac/Updates.swift`, `ci_scripts`)
- what the iPhone app sends, and to whom (`Phone/Sharer.swift`)

Only the latest version gets fixes.
