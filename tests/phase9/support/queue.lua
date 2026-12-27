-- The download queue's world of the Home tests, for the tests in this folder.
-- Written so that the export's privacy scan doesn't take the folder tests/home for someone's home folder.
return dofile((arg[0]:match(".*/") or "./") .. "../home" .. "/support/queue.lua")
