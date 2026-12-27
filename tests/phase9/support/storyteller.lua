-- The same as for the sync tests.
return dofile((arg[0]:match(".*/") or "./") .. "../sync/support/storyteller.lua")
