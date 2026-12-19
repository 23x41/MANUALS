# Struct Layouts

Offsets and sizes in bytes, in decimal, from `gdb`'s `ptype /o` on the debug build. When you see `[rbx+0x28]` and know what `rbx` points to, look here. (0x28 is 40.)

## `struct command`: 32 bytes

One per command, of any kind. Chapter 11:

```c
offset  size   field
     0     4   enum command_type type
     4     4   int flags
     8     4   int line
           4   (hole)
    16     8   REDIRECT *redirects
    24     8   union { ... } value
```

## `struct simple_com`: 24 bytes

A plain command: words and redirections:

```c
offset  size   field
     0     4   int flags
     4     4   int line
     8     8   WORD_LIST *words
    16     8   REDIRECT *redirects
```

## `struct word_list`: 16 bytes

A linked list of words:

```c
offset  size   field
     0     8   struct word_list *next
     8     8   WORD_DESC *word
```

## `struct word_desc`: 16 bytes

One word and its flags:

```c
offset  size   field
     0     8   char *word
     8     4   int flags
           4   (padding)
```

## `struct connection`: 32 bytes

Two commands joined by `;`, `&`, `&&`, a pipe and so on:

```c
offset  size   field
     0     4   int ignore
           4   (hole)
     8     8   COMMAND *first
    16     8   COMMAND *second
    24     4   int connector
           4   (padding)
```

## `struct redirect`: 48 bytes

One redirection. Chapter 17:

```c
offset  size   field
     0     8   struct redirect *next
     8     8   REDIRECTEE redirector
    16     4   int rflags
    20     4   int flags
    24     4   enum r_instruction instruction
           4   (hole)
    32     8   REDIRECTEE redirectee
    40     8   char *here_doc_eof
```

## `struct variable`: 48 bytes

A shell variable. Chapter 19:

```c
offset  size   field
     0     8   char *name
     8     8   char *value
    16     8   char *exportstr
    24     8   sh_var_value_func_t *dynamic_value
    32     8   sh_var_assign_func_t *assign_func
    40     4   int attributes
    44     4   int context
```

## `struct hash_table`: 16 bytes

The header of any hash table:

```c
offset  size   field
     0     8   BUCKET_CONTENTS **bucket_array
     8     4   int nbuckets
    12     4   int nentries
```

## `struct bucket_contents`: 32 bytes

One entry in a hash table:

```c
offset  size   field
     0     8   struct bucket_contents *next
     8     8   char *key
    16     8   void *data
    24     4   unsigned int khash
    28     4   int times_found
```

## `struct array`: 32 bytes

An indexed array: really a linked list:

```c
offset  size   field
     0     8   arrayind_t max_index
     8     8   arrayind_t num_elements
    16     8   struct array_element *head
    24     8   struct array_element *lastref
```

## `struct array_element`: 32 bytes

One element of an indexed array:

```c
offset  size   field
     0     8   arrayind_t ind
     8     8   char *value
    16     8   struct array_element *next
    24     8   struct array_element *prev
```

## `struct builtin`: 48 bytes

One row in the table of builtins. Chapter 14:

```c
offset  size   field
     0     8   char *name
     8     8   sh_builtin_func_t *function
    16     4   int flags
           4   (hole)
    24     8   char * const *long_doc
    32     8   const char *short_doc
    40     8   char *handle
```

## `struct process`: 32 bytes

One process in a job:

```c
offset  size   field
     0     8   struct process *next
     8     4   pid_t pid
    12     4   WAIT status
    16     4   int running
    20     4   int flags
    24     8   char *command
```

## `struct job`: 56 bytes

One job, as listed by `jobs`:

```c
offset  size   field
     0     8   char *wd
     8     8   PROCESS *pipe
    16     4   pid_t pgrp
    20     4   JOB_STATE state
    24     4   int flags
           4   (hole)
    32     8   COMMAND *deferred
    40     8   sh_vptrfunc_t *j_cleanup
    48     8   void *cleanarg
```

## `struct var_context`: 40 bytes

One scope: global, or one function call:

```c
offset  size   field
     0     8   char *name
     8     4   int scope
    12     4   int flags
    16     8   struct var_context *up
    24     8   struct var_context *down
    32     8   HASH_TABLE *table
```
