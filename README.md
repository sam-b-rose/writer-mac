# BearWriter

A prototype fork of Writer for writing and managing [Bear Blog](https://docs.bearblog.dev/) posts through the [Bear Blog API](https://docs.bearblog.dev/api/). The API needs an upgraded blog.

```sh
./build.sh && open build/BearWriter.app
```

1. **Blog › Add Blog…** with your subdomain and an API key from Dashboard › Settings › API. Repeat for each blog. Keys are stored in the Keychain.
2. **Blog › Sync Blogs** (⇧⌘S) pulls posts and pages into `~/Documents/BearWriter/<subdomain>` under `Drafts`, `Published` and `Pages`. A post publishes to the blog whose folder it is in.
3. **File › New** (⌘N) starts a post. **Blog › Publish** (⇧⌘P) or **Save to Blog as Draft** (⌥⌘S) sends it. Saving a published post as a draft unpublishes it.

Each file starts with Bear's header block:

```
title: I like Bears
tags: bears, writing
___
```

- To clear a field on the blog, keep its line and leave the value empty. Deleting the line leaves the blog's value unchanged.
- A post changed both locally and on the blog is skipped by sync. Publishing it asks before overwriting. To take the blog's copy, move the local file to the Trash and sync.
- Move to Trash only removes the local file. **Blog › Delete from Blog…** removes both.

**View › Sort Files By** sorts by name or date (publish date, else modification date), descending by default.

Not yet supported: image upload and blog settings.
